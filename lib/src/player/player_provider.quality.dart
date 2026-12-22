part of 'player_provider.dart';

extension PlayerNotifierQuality on PlayerNotifier {
  /// 本次起播使用的在线音质：会话覆盖优先，其次设置偏好，再次曲目自带
  String get _preferredOnlineQuality =>
      _sessionQualityOverride ??
      _ref.read(settingsProvider).valueOrNull?.onlineQuality ??
      '320k';

  /// 当前生效的在线音质；非在线歌曲返回 null（UI 据此隐藏切音质入口）。
  /// 优先返回实际生效档（探测解析结论），未就绪时回退请求档。
  String? effectiveOnlineQuality(String? onlineSongJson) =>
      (onlineSongJson == null || onlineSongJson.isEmpty)
      ? null
      : (state.currentQuality ?? _preferredOnlineQuality);

  /// 播放中切换在线音质：预解析目标档直链（旧源继续出声），设会话覆盖后
  /// 同曲续播重播；失败回滚覆盖。与移动端 switchQuality 同构。
  Future<bool> switchQuality(String quality) async {
    final item = state.current;
    final json = item?.onlineSongJson;
    if (item == null || json == null || json.isEmpty) return false;
    if (quality == state.currentQuality) return true;
    final prev = _sessionQualityOverride;
    _sessionQualityOverride = quality;
    try {
      // 预解析目标音质直链并缓存到 probe：_playAt 里 startBest 命中缓存
      // 瞬时返回，静音窗口只剩换源与起播缓冲；解析失败静默，降级链交由
      // _playOnline 常规流程处理
      await _prewarmQuality(item, quality);
      // 预解析期间旧源持续走带，续播点取停旧源前的实时位置而非点击时刻，
      // 避免长解析（秒级）导致切完进度跳回
      final resumePos = state.position;
      final ok = await _playAt(state.queueIndex, startAtSecs: resumePos);
      if (!ok) _sessionQualityOverride = prev;
      return ok;
    } catch (e) {
      _sessionQualityOverride = prev;
      AppLog.debug('quality', '切换在线音质失败: $e');
      return false;
    }
  }

  Future<List<String>> qualityOptions() => _probeQualityOptions();

  Future<Map<String, QualitySizeInfo>> qualitySizes() async {
    final item = state.current;
    final json = item?.onlineSongJson ?? item?.onlineInfoJson;
    if (item == null || json == null || json.isEmpty) return const {};
    try {
      final songJson = decodeJsonMap(json);
      final key = _songProbeKey(songJson, item);
      final probe = onlineQualityProbeRegistry.peek(key);
      if (probe == null) return const {};

      final shown = state.availableQualities;
      if (shown.isNotEmpty) {
        final have = {for (final r in probe.resolved) r.requested ?? r.quality};
        final missing = shown.where((q) => !have.contains(q)).toList();
        if (missing.isNotEmpty) {
          await Future.wait(missing.map(probe.probe)).timeout(
            const Duration(seconds: 20),
            onTimeout: () => <QualityProbeResult?>[],
          );
        }
      }

      final entries = probe.resolved;
      if (entries.isEmpty) return const {};
      final metaSizes = _metadataQualitySizes(songJson);
      final out = <String, QualitySizeInfo>{};
      final keys = <String>[
        ...shown,
        for (final r in entries)
          if (r.requested != null && !shown.contains(r.requested)) r.requested!,
      ];
      for (final q in keys) {
        final entry = _entryForShown(entries, q);
        if (entry != null) {
          final cached = _qualitySizeByUrl[entry.url];
          if (cached != null) {
            out[q] = QualitySizeInfo(url: entry.url, bytes: cached);
            continue;
          }
          // 真实体积探测关闭时跳过 Range 请求，仅元数据自报值兜底
          final realSizes =
              _ref.read(settingsProvider).valueOrNull?.showRealQualitySizes ??
              false;
          if (!realSizes) {
            final meta = metaSizes[q];
            if (meta != null) {
              out[q] = QualitySizeInfo(url: entry.url, bytes: meta);
            }
            continue;
          }
          try {
            final raw = await probeUrlSize(url: entry.url);
            final info = jsonDecode(raw);
            final size = info is Map<String, dynamic> ? info['size'] : null;
            if (size is num && size > 0) {
              if (_qualitySizeByUrl.length > 200) _qualitySizeByUrl.clear();
              _qualitySizeByUrl[entry.url] = size.toInt();
              out[q] = QualitySizeInfo(url: entry.url, bytes: size.toInt());
              continue;
            }
          } catch (e) {
            AppLog.debug('quality', '[quality] 单档体积探测失败: $e');
          }
        }
        final meta = metaSizes[q];
        if (meta != null) {
          out[q] = QualitySizeInfo(url: entry?.url ?? '', bytes: meta);
        }
      }
      return out;
    } catch (e) {
      AppLog.debug('quality', '[quality] 体积探测失败: $e');
      return const {};
    }
  }

  void _refreshQualityMenuState(SongQualityProbe probe) {
    state = state.copyWith(
      availableQualities: probe.availableQualities,
      qualityMenuProbing: probe.probing,
    );
  }

  String _songProbeKey(Map<String, dynamic> songJson, QueueItem item) {
    final pid = songJson['pluginId'];
    final src = songJson['source'];
    // 歌曲唯一键：优先平台歌曲 ID（songmid/id/hash）——songJson 顶层没有
    // ID（在 musicInfo 内），旧实现取不到就回退歌名，导致同名不同歌手的
    // 歌共用同一探针缓存（registry 按 key 存 SongQualityProbe），后点的
    // 歌全播放第一首的解析结果。ID 缺失时回退 musicInfo 内容哈希
    //（逐曲唯一），杜绝按歌名碰撞（与 Mobile 端同修）
    final info = songJson['musicInfo'];
    final mid =
        songJson['songmid'] ??
        songJson['id'] ??
        (info is Map<String, dynamic>
            ? (info['songmid'] ?? info['id'] ?? info['hash'])
            : null);
    final String fallbackKey;
    if (info is Map<String, dynamic> && info.isNotEmpty) {
      final digest = sha256.convert(utf8.encode(jsonEncode(info))).toString();
      fallbackKey = 'mi:${digest.substring(0, 16)}';
    } else {
      fallbackKey = item.title;
    }
    final key = mid ?? fallbackKey;
    if (pid != null) {
      return 'plugin:$pid:$key';
    }
    return 'lx:$src:$key';
  }

  Future<List<String>> _declaredQualities(Map<String, dynamic> songJson) async {
    final out = <String>{};
    final pid = songJson['pluginId'];
    if (pid is String && pid.isNotEmpty) {
      final musicInfo = songJson['musicInfo'];
      if (musicInfo is Map) {
        final types = musicInfo['_types'];
        if (types is Map) {
          for (final k in types.keys) {
            final norm = PluginEngine.normalizeQualityKey(k);
            if (norm != null) out.add(norm);
          }
        }
      }
      if (out.isEmpty) {
        try {
          final engine = _ref.read(pluginEngineProvider).valueOrNull;
          final meta = engine?.metadataOf(pid);
          final raw = meta?['supportedQualities'];
          if (raw is List) {
            for (final dq in raw) {
              final norm = PluginEngine.normalizeQualityKey(dq);
              if (norm != null) out.add(norm);
            }
          }
        } catch (e) {
          AppLog.debug('quality', '[quality] 读取插件声明音质失败: $e');
        }
      }
      if (out.isEmpty) {
        out.addAll(const {'128k', '320k', 'flac'});
      }
    } else {
      final types = songJson['_types'];
      if (types is Map) {
        for (final k in types.keys) {
          final norm = PluginEngine.normalizeQualityKey(k);
          if (norm != null) out.add(norm);
        }
      }
    }
    final result = kQualityLadder.where(out.contains).toList();
    return result;
  }

  Future<ResolvedMediaUrl?> Function(String) _buildResolveCallback(
    Map<String, dynamic> songJson,
    QueueItem item,
  ) {
    final hasPlugin = songJson.containsKey('pluginId');
    return (String q) async {
      if (hasPlugin) {
        final u = await _resolvePluginUrl(songJson, q);
        if (u != null && PlayerNotifier._isPlayableUrl(u.url)) return u;
        final musicInfo = asJsonMapOrNull(songJson['musicInfo']) ?? {};
        final fallbackInfo = <String, dynamic>{
          if (jsonStringOrNull(songJson['source'])?.isNotEmpty ?? false)
            'source': songJson['source'],
          ...musicInfo,
        };
        final lx = await _lxResolveQuality(jsonEncode(fallbackInfo), q);
        if (lx != null) return lx;
        return null;
      }
      return _lxResolveQuality(jsonEncode(songJson), q);
    };
  }

  /// 把探测失败的原始错误压成一句短提示（完整文本仍在日志里）。
  String _shortResolveReason(String raw) {
    if (raw.contains('熔断')) return '音源熔断中，稍后自动重试';
    if (raw.contains('鉴权') || raw.contains('卡密') || raw.contains('不支持')) {
      return '音源鉴权失败';
    }
    if (raw.contains('超时') || raw.toLowerCase().contains('timeout')) {
      return '音源请求超时';
    }
    if (raw.contains('rate') || raw.contains('限') || raw.contains('429')) {
      return '音源请求被限流';
    }
    final s = raw.trim();
    return s.length > 24 ? '${s.substring(0, 24)}…' : s;
  }

  Future<void> _prewarmOnlineSizes(QueueItem item) async {
    // 真实体积探测关闭时零预热：起播仅解析当前档，弹层打开再按需补
    if (!(_ref.read(settingsProvider).valueOrNull?.showRealQualitySizes ??
        false)) {
      return;
    }
    final json = item.onlineSongJson ?? item.onlineInfoJson;
    if (json == null || json.isEmpty) return;
    String key;
    try {
      final songJson = decodeJsonMap(json);
      key = _songProbeKey(songJson, item);
    } catch (_) {
      // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
      return;
    }
    if (!_prewarmKeys.add(key)) return;
    if (_prewarmKeys.length > 16) _prewarmKeys.remove(_prewarmKeys.first);
    try {
      final songJson = decodeJsonMap(json);
      final probe = onlineQualityProbeRegistry.ensure(
        key,
        _buildResolveCallback(songJson, item),
      );
      final declared = await _declaredQualities(songJson);
      final targets = declared.isNotEmpty
          ? kQualityLadder.reversed.where(declared.contains).toList()
          : kQualityLadder.reversed
                .where(
                  (q) => isLosslessQuality(q) || q == '320k' || q == '128k',
                )
                .toList();
      await Future.wait(
        targets.map(probe.probe).toList(),
      ).timeout(const Duration(seconds: 30));
      await qualitySizes();
    } catch (e) {
      _prewarmKeys.remove(key);
      AppLog.debug('quality', '预解析音质失败: $e');
    }
  }

  /// 切音质前预解析目标音质直链并缓存到 probe：让旧源在解析期间继续出声，
  /// 网络耗时不落入静音窗口。失败静默返回，正式起播链路（startBest 降级
  /// 链 + 超时兜底）自会处理。
  Future<void> _prewarmQuality(QueueItem item, String quality) async {
    final json = item.onlineSongJson;
    if (json == null || json.isEmpty) return;
    try {
      final songJson = decodeJsonMap(json);
      final key = _songProbeKey(songJson, item);
      final probe = onlineQualityProbeRegistry.ensure(
        key,
        _buildResolveCallback(songJson, item),
      );
      await probe
          .probe(quality)
          .timeout(const Duration(seconds: 20), onTimeout: () => null);
    } catch (e) {
      AppLog.debug('quality', '[quality] 音质预解析失败: $e');
    }
  }

  Future<List<String>> _probeQualityOptions() async {
    // 音质弹窗可能在 widget build 流程中调用本方法，
    // 先让出当前帧，避免 building 期间同步修改 provider 抛异常
    await Future<void>.delayed(Duration.zero);
    final item = state.current;
    if (item == null) return const [];
    final json = item.onlineSongJson ?? item.onlineInfoJson;
    if (json == null || json.isEmpty) return const [];
    try {
      final songJson = decodeJsonMap(json);
      final key = _songProbeKey(songJson, item);
      final probe = onlineQualityProbeRegistry.ensure(
        key,
        _buildResolveCallback(songJson, item),
      );
      _activeProbeKey = key;
      state = state.copyWith(qualityMenuProbing: true);

      final declared = await _declaredQualities(songJson);
      if (declared.isNotEmpty) {
        final base = kQualityLadder.reversed.where(declared.contains).toList();
        state = state.copyWith(
          availableQualities: base,
          qualityMenuProbing: true,
        );
        unawaited(_probeInBackground(probe, declared, base));
        return base;
      }

      final targets = kQualityLadder.reversed
          .where((q) => isLosslessQuality(q) || q == '320k' || q == '128k')
          .toList();
      await Future.wait(targets.map(probe.probe).toList());

      final opts = <String>{...probe.availableQualities};
      final currentQuality = state.currentQuality;
      if (currentQuality != null) opts.add(currentQuality);
      final ordered = kQualityLadder.reversed.where(opts.contains).toList();
      if (ordered.isEmpty) probe.markFailed();
      state = state.copyWith(
        availableQualities: ordered,
        qualityMenuProbing: false,
      );
      return ordered;
    } catch (e) {
      AppLog.error('quality', '[quality] _probeQualityOptions error: $e');
      state = state.copyWith(qualityMenuProbing: false);
      return state.availableQualities;
    }
  }

  Future<void> _probeInBackground(
    SongQualityProbe probe,
    List<String> targets,
    List<String> base,
  ) async {
    try {
      if (await _tryBakaTrustProbe(probe, targets, base)) {
        state = state.copyWith(
          availableQualities: probe.availableQualities,
          qualityMenuProbing: false,
        );
        return;
      }

      if (await _currentIsPluginSong()) {
        // 同一 mf 档位键下多个 quality 键映射同一直链，只探最高档代表，
        // 命中即信任整组声明，省请求
        final groups = <String, List<String>>{};
        for (final q in targets) {
          groups
              .putIfAbsent(PluginEngine.qualityKeyToMfQuality(q), () => [])
              .add(q);
        }
        await Future.wait(
          groups.values.map((grp) async {
            final rep = grp.reduce(
              (a, b) =>
                  kQualityLadder.indexOf(a) > kQualityLadder.indexOf(b) ? a : b,
            );
            try {
              final res = await probe
                  .probe(rep)
                  .timeout(const Duration(seconds: 15));
              if (res != null && res.url.isNotEmpty) {
                probe.trustDeclared(grp);
              }
            } catch (e) {
              AppLog.debug('quality', '[quality] 探测 $rep 失败: $e');
            }
          }),
        );
      } else {
        await Future.wait(
          targets.map(probe.probe).toList(),
        ).timeout(const Duration(seconds: 30));
      }

      final opts = <String>{...probe.availableQualities};
      final currentQuality = state.currentQuality;
      if (currentQuality != null) opts.add(currentQuality);
      if (opts.isEmpty) opts.addAll(base);
      final ordered = kQualityLadder.reversed.where(opts.contains).toList();
      if (ordered.isEmpty) probe.markFailed();
      state = state.copyWith(
        availableQualities: ordered,
        qualityMenuProbing: false,
      );
    } catch (e) {
      AppLog.debug('quality', '音质菜单探测失败: $e');
      state = state.copyWith(qualityMenuProbing: false);
    }
  }

  Future<bool> _currentIsPluginSong() async {
    final item = state.current;
    final json = item?.onlineSongJson ?? item?.onlineInfoJson;
    if (item == null || json == null || json.isEmpty) return false;
    try {
      final songJson = decodeJsonMap(json);
      final pid = jsonStringOrNull(songJson['pluginId']);
      return pid != null && pid.isNotEmpty;
    } catch (_) {
      // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
      return false;
    }
  }

  /// Baka 插件信任探测：最高档实测命中且档位未被降级替换时，信任全部
  /// 声明档（Baka 源声明即真实），省去逐档探测请求。
  Future<bool> _tryBakaTrustProbe(
    SongQualityProbe probe,
    List<String> targets,
    List<String> base,
  ) async {
    if (targets.isEmpty || base.isEmpty) return false;
    final item = state.current;
    final json = item?.onlineSongJson ?? item?.onlineInfoJson;
    if (item == null || json == null || json.isEmpty) return false;
    final String? pluginId;
    try {
      final songJson = decodeJsonMap(json);
      pluginId = jsonStringOrNull(songJson['pluginId']);
    } catch (_) {
      // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
      return false;
    }
    if (pluginId == null || pluginId.isEmpty) return false;
    final engine = _ref.read(pluginEngineProvider).valueOrNull;
    if (engine == null || !bakaManager.isBakaPlugin(engine, pluginId)) {
      return false;
    }

    final top = targets.reduce(
      (a, b) => kQualityLadder.indexOf(a) > kQualityLadder.indexOf(b) ? a : b,
    );
    final res = await probe.probe(top).timeout(const Duration(seconds: 10));
    if (res == null || res.url.isEmpty) return false;
    if (res.quality != top) {
      AppLog.info(
        'quality',
        '[quality] Baka 最高档 $top 实际返回 ${res.quality}，回退逐档实测',
      );
      return false;
    }
    probe.trustDeclared(base);
    AppLog.info(
      'quality',
      '[quality] Baka 信任模式命中，声明档全量可用 ${probe.availableQualities}',
    );
    return true;
  }

  QualityProbeResult? _entryForShown(
    List<QualityProbeResult> entries,
    String q,
  ) {
    for (final r in entries) {
      if (r.requested == q) return r;
    }
    for (final r in entries) {
      if (r.quality == q) return r;
    }
    return null;
  }

  Map<String, int> _metadataQualitySizes(Map<String, dynamic> songJson) {
    final out = <String, int>{};
    void scan(dynamic raw) {
      if (raw is! Map) return;
      final m = raw.cast<String, dynamic>();
      for (final entry in m.entries) {
        final norm = PluginEngine.normalizeQualityKey(entry.key);
        if (norm == null || out.containsKey(norm)) continue;
        final v = entry.value;
        final size = v is Map ? v['size'] : null;
        final bytes = PlayerNotifier._parseQualitySize(size);
        if (bytes != null) out[norm] = bytes;
      }
    }

    final musicInfo = songJson['musicInfo'];
    if (musicInfo is Map) {
      final info = musicInfo.cast<String, dynamic>();
      final rawData = info['rawData'];
      if (rawData is Map) {
        scan(rawData.cast<String, dynamic>()['qualities']);
      }
      scan(info['qualities']);
      scan(info['_types']);
      scan(info['lx_types']);
    }
    scan(songJson['qualities']);
    scan(songJson['_types']);
    scan(songJson['lx_types']);
    return out;
  }
}
