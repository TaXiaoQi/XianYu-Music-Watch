part of 'link_provider.dart';

extension LinkControllerAuthTransport on LinkController {
  void _resetAuth() {
    _authTimer?.cancel();
    _authTimer = null;
    _peerAuthed = false;
    _myAuthNonce = null;
  }

  /// 链路建立后发起鉴权：手表是密钥唯一授予方，无密钥则生成并持久化。
  Future<void> _startAuth() async {
    _authTimer?.cancel();
    _authTimer = Timer(kLinkAuthTimeout, () {
      if (_disposed || _peerAuthed) return;
      AppLog.warn('link', '链路鉴权超时，断开重连');
      _killLink(reschedule: true);
    });
    if (_pairSecret == null) {
      try {
        _pairSecret = await readPairSecret() ?? await _newPairSecret();
      } catch (e) {
        AppLog.warn('link', '加载配对密钥失败: $e');
        return;
      }
    }
    if (_disposed ||
        _pairSecret == null ||
        _linkState.phase != LinkPhase.connected) {
      return;
    }
    final nonce = randomNonceHex();
    _myAuthNonce = nonce;
    _send(LinkMessage.authChallenge(nonce: nonce));
  }

  Future<String> _newPairSecret() async {
    final fresh = generatePairSecret();
    await writePairSecret(fresh);
    return fresh;
  }

  Future<void> _onAuthChallenge(LinkMessage msg) async {
    final nonce = msg.payload['nonce'] as String? ?? '';
    // grant 仅手机侧消费：手表是授予方，忽略该字段
    var secret = _pairSecret;
    if (secret == null) {
      // _startAuth 的异步加载尚未完成时质询可能先到：按需重读而不是丢弃，
      // 否则对端收不到 proof 会走 10s 超时判死（冷启动首连被踢的根源）
      try {
        secret = await readPairSecret();
        _pairSecret = secret;
      } catch (e) {
        AppLog.warn('link', '读取配对密钥失败: $e');
      }
    }
    if (nonce.isEmpty || secret == null) {
      AppLog.warn('link', '收到鉴权质询但无配对密钥，忽略');
      return;
    }
    _send(
      LinkMessage.authProof(
        proof: authProofHex(nonceHex: nonce, secretBase64: secret),
      ),
    );
  }

  void _onAuthProof(LinkMessage msg) {
    // 已鉴权后到达的重复/杂散 proof 一律忽略，不得拆除健康链路
    if (_peerAuthed) return;
    final proof = msg.payload['proof'] as String? ?? '';
    final request = msg.payload['request'] == true;
    final nonce = _myAuthNonce;
    final secret = _pairSecret;
    if (nonce != null &&
        secret != null &&
        verifyAuthProof(
          nonceHex: nonce,
          secretBase64: secret,
          proofHex: proof,
        )) {
      _onPeerAuthed();
      return;
    }
    // 对端无密钥（重装/清数据）：仅用户手动发起的链路才重新授予，
    // 自动重连一律拒绝，防配对失效后被静默放行
    if (request && _userInitiated && _linkState.phase == LinkPhase.connected) {
      unawaited(_grantNewSecret());
      return;
    }
    if (request) {
      AppLog.warn('link', '对端请求授予配对密钥，但本次非用户发起，拒绝');
    } else {
      AppLog.warn('link', '配对密钥校验失败，断开链路');
    }
    _killLink(reschedule: true);
  }

  /// 重新生成密钥授予对端（仅用户手动发起的链路）。
  Future<void> _grantNewSecret() async {
    try {
      _pairSecret = await _newPairSecret();
    } catch (e) {
      AppLog.warn('link', '生成新配对密钥失败: $e');
      _killLink(reschedule: true);
      return;
    }
    if (_disposed || _linkState.phase != LinkPhase.connected) return;
    final nonce = randomNonceHex();
    _myAuthNonce = nonce;
    _send(LinkMessage.authChallenge(nonce: nonce, grant: _pairSecret));
  }

  void _onPeerAuthed() {
    _authTimer?.cancel();
    _authTimer = null;
    _myAuthNonce = null;
    _userInitiated = false;
    if (!_peerAuthed) {
      _peerAuthed = true;
      AppLog.debug('link', '链路鉴权通过');
    }
  }

  // ---- 权限 ----

  void _onPermission(bool granted) {
    if (granted &&
        _linkState.autoEnabled &&
        _linkState.pairedAddress != null &&
        _linkState.phase == LinkPhase.disconnected) {
      _attemptConnect();
    }
  }

  void _send(LinkMessage msg) {
    try {
      for (final frame in encodeFrames(msg, nextSeq: _nextSeq)) {
        if (_viaCloud) {
          unawaited(_cloud.send(frame));
        } else {
          unawaited(_channel.send(frame));
        }
      }
    } catch (e) {
      AppLog.warn('link', '发送链路消息失败: $e');
    }
  }

  String? _linkCoverPathFor(String songId) {
    if (songId.isEmpty) return null;
    final digest = sha1.convert(utf8.encode(songId)).toString();
    return '${Directory.systemTemp.path}/xianyu_link_cover_$digest.jpg';
  }

  Future<String?> _saveLinkCover(String songId, String base64Data) async {
    try {
      final bytes = base64Decode(base64Data);
      if (bytes.isEmpty) return null;
      final coverPath = _linkCoverPathFor(songId);
      if (coverPath == null) return null;
      final f = File(coverPath);
      await f.writeAsBytes(bytes, flush: true);
      try {
        final dir = Directory.systemTemp;
        final prefix = '${dir.path}/xianyu_link_cover_';
        final olds = <File>[];
        await for (final e in dir.list()) {
          if (e is File && e.path.startsWith(prefix) && e.path != f.path) {
            olds.add(e);
          }
        }
        final sorted = olds.map((e) {
          try {
            return (e, e.statSync().modified);
          } catch (err) {
            AppLog.debug('link', '读取联动封面修改时间失败: $err');
            return (e, DateTime.fromMillisecondsSinceEpoch(0));
          }
        }).toList()..sort((a, b) => b.$2.compareTo(a.$2));
        for (var i = 2; i < sorted.length; i++) {
          try {
            await sorted[i].$1.delete();
          } catch (e) {
            AppLog.debug('link', '删除旧联动封面失败: $e');
          }
        }
      } catch (e) {
        AppLog.debug('link', '清理旧联动封面失败: $e');
      }
      return f.path;
    } catch (e) {
      AppLog.warn('link', '保存联动封面失败: $e');
      return null;
    }
  }
}
