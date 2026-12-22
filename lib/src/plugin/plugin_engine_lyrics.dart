part of 'plugin_engine.dart';

extension PluginEngineLyrics on PluginEngine {
  Future<Map<String, dynamic>?> resolveLxUrl(
    Map<String, dynamic> songInfo,
    String quality,
  ) async {
    final source = songInfo['source']?.toString() ?? '';
    // kg 源按请求档位改写 hash（扩展档走 ResFileHash 等，不再共用默认 hash）
    final effectiveSongInfo = source == 'kg'
        ? await _kgQualityHashSongInfo(songInfo, quality)
        : songInfo;
    final songId = await _lxCacheSongId(effectiveSongInfo, quality);
    if (source.isEmpty || songId.isEmpty) return null;
    final cacheKey = '$source/$songId/$quality';

    final cached = _lxUrlCache[cacheKey];
    if (cached != null) {
      if (cached.expiresAt.isAfter(DateTime.now())) {
        return {
          'type': cached.type,
          'url': cached.url,
          'headers': cached.headers,
        };
      }
      _lxUrlCache.remove(cacheKey);
    }

    final inflight = _lxUrlInflight[cacheKey];
    if (inflight != null) return inflight;

    final task = _resolveLxUrlInner(
      effectiveSongInfo,
      source,
      quality,
      cacheKey,
    );
    _lxUrlInflight[cacheKey] = task;
    try {
      return await task;
    } finally {
      if (identical(_lxUrlInflight[cacheKey], task)) {
        unawaited(_lxUrlInflight.remove(cacheKey));
      }
    }
  }

  Future<Map<String, dynamic>?> _resolveLxUrlInner(
    Map<String, dynamic> songInfo,
    String source,
    String quality,
    String cacheKey,
  ) async {
    final sources = await store.loadSources();
    final lxPlugins = sources
        .where((p) => p.enabled && p.format == PluginFormat.lx)
        .toList();
    if (lxPlugins.isEmpty) return null;
    // 候选计划 core 单点（plugins::resolve_plan，三端同口径）：声明支持
    // 该音源的插件优先，无声明放弃（lx 协议 musicUrl 的 source 必须是插件
    // 声明支持的平台，盲试只会收获「未开放平台」错误）。native 不可用回退
    // 旧的 preferred/fallback 排序。
    List<PluginSource> candidates;
    try {
      final planJson = await frb.pluginPlanMusicUrlResolve(
        pluginsJson: jsonEncode(
          lxPlugins
              .map(
                (p) => {
                  'id': p.id,
                  'name': p.name,
                  'format': p.format.name,
                  'enabled': p.enabled,
                  'sources': p.sources,
                },
              )
              .toList(),
        ),
        source: source,
      );
      final ids = decodeJsonList(planJson)
          .map((e) => e is Map ? e['pluginId']?.toString() ?? '' : '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      candidates = ids
          .map((id) => lxPlugins.where((p) => p.id == id).firstOrNull)
          .whereType<PluginSource>()
          .toList();
    } catch (e) {
      AppLog.debug('plugin', '读取 LX 插件列表失败，回退已加载列表: $e');
      final preferred = lxPlugins
          .where((p) => p.sources.contains(source))
          .toList();
      final fallback = lxPlugins
          .where((p) => !p.sources.contains(source))
          .toList();
      candidates = [...preferred, if (preferred.isEmpty) ...fallback];
    }
    for (final plugin in candidates) {
      final result = await getMusicUrl(plugin, source, songInfo, quality);
      final url = jsonStringOrNull(result?['url']);
      if (result == null || url == null || url.isEmpty) continue;
      if (_lxUrlCache.length >= 500) {
        final now = DateTime.now();
        _lxUrlCache.removeWhere((_, e) => e.expiresAt.isBefore(now));
        while (_lxUrlCache.length >= 500) {
          _lxUrlCache.remove(_lxUrlCache.keys.first);
        }
      }
      _lxUrlCache[cacheKey] = (
        url: url,
        type: jsonStringOrNull(result['type']) ?? quality,
        headers: jsonStringMapOrNull(result['headers']),
        expiresAt: DateTime.now().add(PluginEngine._lxUrlCacheTtl),
      );
      return result;
    }
    return null;
  }

  Future<Map<String, dynamic>?> getLyric(
    PluginSource source,
    String sourceKey,
    Map<String, dynamic> songInfo,
  ) async {
    if (source.format.usesMfSandbox) {
      return getMusicFreeLyric(source, songInfo);
    }
    final response = await lxRequest(source, 'lyric', {
      'source': sourceKey,
      'musicInfo': songInfo,
    }, timeoutMs: PluginEngine._lyricTimeout);
    return _normalizeLyricResponse(response);
  }

  Future<Map<String, dynamic>?> getMusicFreeLyric(
    PluginSource source,
    Map<String, dynamic> songInfo,
  ) async {
    await ensureLoaded(source);
    if (songInfo.isEmpty) return null;
    final raw = songInfo['rawData'];
    final musicItem = raw is Map<String, dynamic>
        ? Map<String, dynamic>.from(raw)
        : Map<String, dynamic>.from(songInfo);
    if (musicItem['platform'] == null) {
      musicItem['platform'] = source.name;
    }
    if (!musicItem.containsKey('title') && songInfo.containsKey('name')) {
      musicItem['title'] = songInfo['name'];
    }
    if (!musicItem.containsKey('artist') && songInfo.containsKey('singer')) {
      musicItem['artist'] = songInfo['singer'];
    }
    if (!musicItem.containsKey('id') && songInfo.containsKey('songmid')) {
      musicItem['id'] = songInfo['songmid'];
    }
    try {
      final response = await call(source.id, 'getLyric', [
        musicItem,
      ], timeoutMs: PluginEngine._lyricTimeout);
      return await _normalizeLyricResponse(response);
    } catch (e) {
      AppLog.warn('plugin', '获取歌词失败: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> _normalizeLyricResponse(
    dynamic response,
  ) async {
    if (response == null) return null;
    if (response is String) {
      final text = response.trim();
      return text.isEmpty
          ? null
          : {
              'lyric': text,
              'tlyric': null,
              'rlyric': null,
              'lxlyric': null,
              'yrc': null,
              'qrc': null,
              'eslrc': null,
            };
    }
    if (response is! Map) return null;
    final obj = response.cast<String, dynamic>();
    final mainRaw = _pickString([obj['lyric'], obj['rawLrc'], obj['lrc']]);
    // Baka 系 crypt:1 返回未解密 QRC/e-lrc hex 密文（主文/译文/罗马音同批
    // 加密）——调后端 qrc_decrypt 解密复用（三端同一能力）；失败置空走无歌词
    final encrypted = pluginLyricLooksEncrypted(mainRaw);
    final lyric = encrypted ? '' : mainRaw;
    var tlyric = _pickString([
      obj['tlyric'],
      obj['translation'],
      obj['translateLyric'],
    ]);
    var rlyric = _pickString([obj['rlyric'], obj['romanization']]);
    final lxlyric = _pickString([obj['lxlyric']]);
    final yrc = _pickString([obj['yrc']]);
    var qrc = _pickString([obj['qrc']]);
    final eslrc = _pickString([
      obj['eslrc'],
      obj['enhancedLrc'],
      obj['enh_lrc'],
    ]);
    if (encrypted) {
      final decrypted = await decryptPluginLyricText(mainRaw);
      if (decrypted != null && decrypted.trim().isNotEmpty) {
        qrc = decrypted;
        if (tlyric.isNotEmpty && pluginLyricLooksEncrypted(tlyric)) {
          tlyric = await decryptPluginLyricText(tlyric) ?? '';
        }
        if (rlyric.isNotEmpty && pluginLyricLooksEncrypted(rlyric)) {
          rlyric = await decryptPluginLyricText(rlyric) ?? '';
        }
      } else {
        tlyric = '';
        rlyric = '';
      }
    }
    if (lyric.isEmpty &&
        lxlyric.isEmpty &&
        yrc.isEmpty &&
        qrc.isEmpty &&
        eslrc.isEmpty) {
      return null;
    }
    return {
      'lyric': lyric,
      'tlyric': tlyric.isEmpty ? null : tlyric,
      'rlyric': rlyric.isEmpty ? null : rlyric,
      'lxlyric': lxlyric.isEmpty ? null : lxlyric,
      'yrc': yrc.isEmpty ? null : yrc,
      'qrc': qrc.isEmpty ? null : qrc,
      'eslrc': eslrc.isEmpty ? null : eslrc,
    };
  }

  Future<String?> getPic(
    PluginSource source,
    String sourceKey,
    Map<String, dynamic> songInfo,
  ) async {
    final response = await lxRequest(source, 'pic', {
      'source': sourceKey,
      'musicInfo': songInfo,
    });
    if (response is! String ||
        response.isEmpty ||
        response.length > 2048 ||
        !RegExp(r'^https?:').hasMatch(response)) {
      return null;
    }
    return response;
  }

  // ==================== 搜索 ====================

  Future<List<PluginSearchResult>> searchInPlugin(
    PluginSource source,
    String sourceKey,
    String keyword, {
    int limit = 30,
  }) async {
    return lxHostSearchFallback(source, sourceKey, keyword, limit: limit);
  }

  // ==================== 生命周期 ====================

  Future<void> destroy(String pluginId) async {
    final id = _resolveId(pluginId);
    _ready.remove(id);
    _metadata.remove(id);
    _aliases.removeWhere((k, v) => k == pluginId || v == id);
    try {
      await frb.pluginEngineDestroy(dataDir: dataDir, pluginId: id);
    } catch (e) {
      AppLog.debug('plugin', '销毁插件实例 $id 失败: $e');
    }
  }

  Future<void> destroyAll() async {
    _ready.clear();
    _metadata.clear();
    _aliases.clear();
    try {
      await frb.pluginEngineDestroyAll(dataDir: dataDir);
    } catch (e) {
      AppLog.debug('plugin', '销毁全部插件实例失败: $e');
    }
  }

  // ==================== 工具 ====================

  void _emitLogs(List<EngineLog> logs) {
    for (final entry in logs) {
      switch (entry.level) {
        case 'error':
          AppLog.error('plugin', '[plugin:js] ${entry.message}');
        case 'warn':
          AppLog.warn('plugin', '[plugin:js] ${entry.message}');
        default:
          AppLog.debug('plugin', '[plugin:js] ${entry.message}');
      }
    }
  }

  List<dynamic> _toCloneableArgs(List<dynamic> args) {
    return args.map((arg) {
      if (arg == null) return arg;
      if (arg is String || arg is num || arg is bool) return arg;
      try {
        return jsonDecode(jsonEncode(arg));
      } catch (_) {
        // 解析兜底：不可序列化参数按 null 传递
        return null;
      }
    }).toList();
  }

  String _pickString(List<dynamic> values) {
    for (final v in values) {
      if (v is String && v.isNotEmpty) return v;
    }
    return '';
  }
}
