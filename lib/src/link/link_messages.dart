part of 'link_provider.dart';

extension LinkControllerMessages on LinkController {
  // ---- 保活与插值 ----

  void _startAlive() {
    _heartbeat?.cancel();
    _interpolate?.cancel();
    _heartbeat = Timer.periodic(LinkController._heartbeatInterval, (_) {
      if (_linkState.phase != LinkPhase.connected) return;
      _send(
        LinkMessage(LinkMsgType.ping, {
          't': DateTime.now().millisecondsSinceEpoch,
        }),
      );
      if (DateTime.now().difference(_lastFrame) > LinkController._deadAfter) {
        // 判死后必须 Dart 自愈：两端原生 disconnect() 都不回传
        // onConnection(false)（ohos 甚至没有断连信号，sppRead 无 EOF），
        // 若这里只调 _channel.disconnect() 干等事件，phase 会永久停在
        // connected —— 表现就是「显示已连接但完全没反应」，只能手动断开重连。
        // 覆盖安装新版本杀掉对端进程是这一路径最常见的触发场景。
        _killLink(reschedule: false);
        // 蓝牙刚被判死，再烧满 60s 蓝牙窗口只会让状态迟迟不刷新；
        // 有云 key 就立刻走云兜底，云也不通再退回蓝牙退避重连。
        if (_cloudKey.isNotEmpty && _linkState.autoEnabled) {
          _btPhaseStart = null;
          _tryCloud();
        } else {
          _scheduleReconnect();
        }
      }
    });
    _interpolate = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_linkState.phase != LinkPhase.connected || !_linkState.isPlaying) {
        return;
      }
      if (isAmbient?.call() ?? false) return;
      final now = _linkState.now;
      if (now == null) return;
      final elapsed = DateTime.now().difference(_posAt).inMilliseconds / 1000.0;
      final p = _posBase + elapsed;
      final clamped = p >= now.duration ? now.duration : p;
      if ((clamped - _linkState.position).abs() < 0.01) return;
      _linkState = _linkState.copyWith(position: clamped);
    });
  }

  void _stopAlive() {
    _heartbeat?.cancel();
    _heartbeat = null;
    _interpolate?.cancel();
    _interpolate = null;
  }

  // ---- 消息入口 ----

  void _onRaw(Uint8List bytes) {
    _lastFrame = DateTime.now();
    for (final raw in _decoder.feed(bytes)) {
      final msg = _openInbound(raw);
      if (msg != null) _onMessage(msg);
    }
  }

  /// 入站解密（fail-closed）：握手帧明文放行；鉴权通过后其余帧必须为
  /// 合法加密信封，明文/篡改/错密钥帧一律丢弃。
  LinkMessage? _openInbound(LinkMessage msg) {
    if (kIsLinkHandshakeType(msg.type)) return msg;
    if (!_peerAuthed) return msg; // 未鉴权：业务帧由 _onMessage 丢弃
    final cipher = _recvCipher;
    if (cipher == null) return null;
    final plain = cipher.openPayload(msg.type, msg.payload);
    if (plain == null) return null;
    try {
      final decoded = jsonDecode(plain);
      if (decoded is! Map) return null;
      return LinkMessage(msg.type, Map<String, dynamic>.from(decoded));
    } catch (_) {
      // 兜底：加密业务帧解密/认证失败，按无效帧丢弃
      return null;
    }
  }

  void _onMessage(LinkMessage msg) {
    if (LinkController._requiresAuth(msg.type) && !_peerAuthed) {
      AppLog.debug('link', '未鉴权丢弃业务帧: 0x${msg.type.toRadixString(16)}');
      return;
    }
    switch (msg.type) {
      case LinkMsgType.state:
        _linkState = _linkState.copyWith(
          isPlaying: msg.payload['isPlaying'] == true,
          playMode: linkPlayModeFromString(
            jsonStringOrNull(msg.payload['playMode']),
          ),
          liked: msg.payload['liked'] == true,
          volume: jsonNumOrNull(msg.payload['volume'])?.toDouble(),
          mvPhase: jsonStringOrNull(msg.payload['mvPhase']),
        );
      case LinkMsgType.nowPlaying:
        final now = LinkNowPlaying.fromPayload(msg.payload);
        final preCover = _linkCoverPathFor(now.id);
        final isSameTrack = _linkState.now?.id == now.id;
        if (!isSameTrack) {
          _posBase = 0;
          _posAt = DateTime.now();
        }
        _linkState = _linkState.copyWith(
          now: now,
          position: isSameTrack ? _linkState.position : 0,
        );
        if (preCover != null && !_disposed && _linkState.now?.id == now.id) {
          // 不在消息处理同步路径做 existsSync；封面缺失时由 Image errorBuilder 兜底
          _linkState = _linkState.copyWith(now: now.copyWith(cover: preCover));
        }
        final cachedLyric = _lyricCache[now.id];
        if (cachedLyric != null) {
          _linkState = _linkState.copyWith(
            lyricSongId: now.id,
            lyricPayload: cachedLyric,
          );
        }
        final coverData = jsonStringOrNull(msg.payload['coverData']);
        if (coverData != null && coverData.isNotEmpty) {
          unawaited(
            _saveLinkCover(now.id, coverData).then((path) {
              if (_disposed || path == null || _linkState.now?.id != now.id) {
                return;
              }
              _linkState = _linkState.copyWith(now: now.copyWith(cover: path));
            }),
          );
        }
        final lifecycle =
            WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
        if (lifecycle != AppLifecycleState.resumed) {
          onBackgroundNowPlaying?.call(now.title, now.artist);
        }
      case LinkMsgType.position:
        if (isAmbient?.call() ?? false) break;
        final pos = jsonNumOrNull(msg.payload['pos'])?.toDouble() ?? 0;
        _posBase = pos;
        _posAt = DateTime.now();
        _linkState = _linkState.copyWith(position: pos);
      case LinkMsgType.lyric:
        final lyric = msg.payload['lyric'];
        if (lyric is! Map) break;
        final id = jsonStringOrNull(lyric['id']);
        final payload = jsonStringOrNull(lyric['payload']);
        if (id == null || id.isEmpty || payload == null) break;
        _linkState = _linkState.copyWith(
          lyricSongId: id,
          lyricPayload: payload,
        );
      case LinkMsgType.precache:
        final p = msg.payload['precache'];
        if (p is! Map) break;
        final pid = jsonStringOrNull(p['id']);
        if (pid == null || pid.isEmpty) break;
        final pcover = jsonStringOrNull(p['cover']);
        if (pcover != null && pcover.isNotEmpty) {
          unawaited(_saveLinkCover(pid, pcover));
        }
        final plyric = jsonStringOrNull(p['lyric']);
        if (plyric != null && plyric.isNotEmpty) {
          if (_lyricCache.length > 8) _lyricCache.clear();
          _lyricCache[pid] = plyric;
        }
      case LinkMsgType.hello:
        final ver = jsonIntOrNull(msg.payload['ver']);
        if (ver != null && ver < kLinkProtocolVersion) {
          AppLog.warn('link', '对端协议版本过低（$ver），断开重连');
          _killLink(reschedule: true);
        }
      case LinkMsgType.pong:
      case LinkMsgType.bye:
        break;
      case LinkMsgType.authChallenge:
        unawaited(_onAuthChallenge(msg));
      case LinkMsgType.authProof:
        _onAuthProof(msg);
      case LinkMsgType.effects:
        final fx = msg.payload['fx'];
        if (fx is Map) {
          try {
            _fxMgr?.applyRemote(
              SoundEffectSettings.fromJson(Map<String, dynamic>.from(fx)),
            );
          } catch (e) {
            AppLog.debug('link', '应用远端音效设置失败: $e');
          }
        }
      case LinkMsgType.cloudBind:
        unawaited(_onCloudBind(msg.payload['cloud_bind']));
      case LinkMsgType.backupAck:
        final result = jsonStringOrNull(msg.payload['result']) ?? '';
        final pending = _backupAckCompleter;
        if (pending != null && !pending.isCompleted) {
          pending.complete(result);
        }
      default:
        break;
    }
  }

  Future<void> _onCloudBind(Object? bind) async {
    if (bind is! Map) return;
    final key = jsonStringOrNull(bind['key']);
    final url = jsonStringOrNull(bind['url']);
    if (key == null || key.isEmpty) return;
    final trimmedUrl = url?.trim() ?? '';
    if (trimmedUrl.isNotEmpty) {
      // 中继地址来自对端帧：必须校验协议/主机归属，避免把登录 token
      // 发往任意 WebSocket（含 ws:// 明文）。
      final uri = Uri.tryParse(trimmedUrl);
      final validator = relayUrlValidator;
      final trusted = uri != null && validator != null && await validator(uri);
      if (!trusted) {
        AppLog.warn('link', '拒绝不可信的云中继地址: $trimmedUrl');
        return;
      }
    }
    _cloudKey = key;
    if (trimmedUrl.isNotEmpty) _cloudUrl = trimmedUrl;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('watch.cloudKey', _cloudKey);
    if (_cloudUrl.isNotEmpty) {
      await prefs.setString('watch.cloudUrl', _cloudUrl);
    }
    if (_disposed) return;
    if (_active &&
        _linkState.phase == LinkPhase.disconnected &&
        _linkState.autoEnabled) {
      _reconnect?.cancel();
      _backoff = LinkController._minBackoff;
      _attemptConnect();
    }
  }
}
