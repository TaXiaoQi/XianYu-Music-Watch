part of 'player_provider.dart';

extension PlayerNotifierOnline on PlayerNotifier {
  /// 下载解密加密流到临时文件（QMC2 ekey / CENC cek，Rust 侧解密），带
  /// 磁盘缓存与容量清理。与移动端 _decryptUrlToTemp 同构；缓存上限取 8
  /// （腕上存储有限，解密产物为全量明文音频）。
  Future<String> _decryptUrlToTemp(
    String url,
    Map<String, String>? headers, {
    String? ekey,
    String? cek,
  }) async {
    final cached = _decryptPathCache[url];
    if (cached != null) {
      try {
        final f = File(cached);
        if (await f.exists() && await f.length() > 0) return cached;
      } catch (e) {
        AppLog.warn('play', '校验解密缓存失败: $e');
      }
    }
    final dir = Directory(
      p.join((await getTemporaryDirectory()).path, 'xianyu_decrypt'),
    );
    if (!await dir.exists()) await dir.create(recursive: true);
    final list = <({File file, DateTime modified})>[];
    await for (final e in dir.list(followLinks: false)) {
      if (e is! File) continue;
      try {
        list.add((file: e, modified: (await e.stat()).modified));
      } catch (err) {
        AppLog.warn('play', '读取解密缓存时间失败: $err');
      }
    }
    list.sort((a, b) => a.modified.compareTo(b.modified));
    final removeCount = list.length - PlayerNotifier._decryptCacheMax + 1;
    for (var i = 0; i < removeCount && i < list.length; i++) {
      try {
        await list[i].file.delete();
      } catch (e) {
        AppLog.warn('play', '清理解密缓存旧文件失败: $e');
      }
    }
    final dest = p.join(
      dir.path,
      'dec_${sha256.convert(utf8.encode(url)).toString().substring(0, 24)}.tmp',
    );
    final destFile = File(dest);
    if (await destFile.exists()) {
      try {
        if (await destFile.length() > 0) {
          _decryptPathCache[url] = dest;
          return dest;
        }
        await destFile.delete();
      } catch (e) {
        AppLog.warn('play', '处理解密缓存文件失败: $e');
      }
    }
    final plainPath = await downloadOnlineSong(
      url: url,
      destPath: dest,
      ekey: ekey,
      cek: cek,
      headersJson: jsonEncode(headers ?? <String, String>{}),
    );
    _decryptPathCache[url] = plainPath;
    if (_decryptPathCache.length > PlayerNotifier._decryptCacheMax) {
      final key0 = _decryptPathCache.keys.first;
      _decryptPathCache.remove(key0);
    }
    return plainPath;
  }

  /// 汽水原生取流（lx://qs）：Rust 侧 track_v2 → 按品质选档 → PlayAuth→CEK，
  /// 绕过 lx 源脚本（脚本仅回 url，无 cek 通道）。加密流由播放器 CENC 通道解密。
  Future<ResolvedMediaUrl?> _resolveQsUrl(
    String quality,
    Map<String, dynamic> songInfo,
  ) async {
    final trackId = (songInfo['songmid'] ?? songInfo['id'] ?? '').toString();
    if (trackId.isEmpty) return null;
    try {
      final raw = await resolveQsPlay(
        trackId: trackId,
        quality: quality,
      ).timeout(const Duration(seconds: 10));
      final data = decodeJsonMap(raw);
      final url = jsonStringOrNull(data['url']);
      if (url == null || url.isEmpty) return null;
      final h = data['headers'];
      final cek = jsonStringOrNull(data['cek']);
      AppLog.info(
        'qs',
        '[qsResolve] track=$trackId q=${data['quality']} cek=${cek != null}',
      );
      return ResolvedMediaUrl(
        url: url,
        headers: h is Map ? h.cast<String, String>() : null,
        quality: jsonStringOrNull(data['quality']) ?? quality,
        cek: (cek == null || cek.isEmpty) ? null : cek,
      );
    } catch (e) {
      AppLog.warn('qs', '[qsResolve] track=$trackId 失败: $e');
      return null;
    }
  }

  /// 按音质解析插件直链：沙箱格式（mf/baka）走 pluginGetMediaUrl 分发层
  /// 自带降级链（fallback pause 只试请求档），lx 格式走 getMusicUrl 单档
  /// 直取；qs 源走原生取流。
  Future<ResolvedMediaUrl?> _resolvePluginUrl(
    Map<String, dynamic> songJson,
    String quality,
  ) async {
    final pluginId = jsonStringOrNull(songJson['pluginId']) ?? '';
    if (pluginId.isEmpty) return null;
    final format = jsonStringOrNull(songJson['format']) ?? 'lx';
    final sourceKey = jsonStringOrNull(songJson['source']) ?? '';
    final musicInfo = asJsonMapOrNull(songJson['musicInfo']) ?? {};
    final engine = await _ref.read(pluginEngineProvider.future);
    final source = await _findPluginSource(engine, pluginId);
    if (source == null) return null;
    if (usesMfSandboxValue(format)) {
      return pluginGetMediaUrl(
        engine,
        source,
        musicInfo,
        preferred: quality,
        fallback: 'pause',
      );
    }
    if (sourceKey == 'qs') {
      return _resolveQsUrl(quality, songJson);
    }
    final result = await engine.getMusicUrl(
      source,
      sourceKey,
      musicInfo,
      quality,
    );
    final url = jsonStringOrNull(result?['url']);
    if (result == null || url == null || !PlayerNotifier._isPlayableUrl(url)) {
      return null;
    }
    final h = result['headers'];
    return ResolvedMediaUrl(
      url: url,
      headers: h is Map ? h.cast<String, String>() : null,
      quality: quality,
    );
  }

  Future<ResolvedMediaUrl?> _lxResolveQuality(
    String songInfoJson,
    String quality,
  ) async {
    try {
      final songInfo = decodeJsonMap(songInfoJson);
      // qs 源走原生取流（带 CENC cek），不依赖 lx 源脚本
      if (songInfo['source'] == 'qs') {
        return await _resolveQsUrl(quality, songInfo);
      }
      final engine = await _ref.read(pluginEngineProvider.future);
      final resolved = await engine
          .resolveLxUrl(songInfo, quality)
          .timeout(const Duration(seconds: 8));
      final url = jsonStringOrNull(resolved?['url']);
      if (url == null || !PlayerNotifier._isPlayableUrl(url)) {
        AppLog.warn('lx', '[lxResolve] 插件 $quality 无结果/非法直链: $url');
        return null;
      }
      return ResolvedMediaUrl(
        url: url,
        headers: jsonStringMapOrNull(resolved?['headers']),
      );
    } catch (e) {
      AppLog.error('lx', '[lxResolve] 插件 $quality 异常: $e');
      return null;
    }
  }

  Future<PluginSource?> _findPluginSource(
    PluginEngine engine,
    String pluginId,
  ) async {
    final sources = await engine.store.loadSources();
    for (final s in sources) {
      if (s.id == pluginId) return s;
    }
    return null;
  }
}
