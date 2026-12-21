part of 'plugin_engine.dart';

extension PluginEngineMedia on PluginEngine {
  /// mf 协议歌曲条目归一化：rawData 展开、platform/title/artist/id 补齐。
  /// mf 与 baka 两条 arm 共用的宿主设施（本方法不含任何 baka 分支）。
  Map<String, dynamic> prepareMusicItem(
    PluginSource source,
    Map<String, dynamic> songInfo,
  ) {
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
    if (!musicItem.containsKey('songmid') && songInfo.containsKey('songmid')) {
      musicItem['songmid'] = songInfo['songmid'];
    }
    return musicItem;
  }

  Future<ResolvedMediaUrl?> getMusicFreeUrl(
    PluginSource source,
    Map<String, dynamic> songInfo, {
    String preferred = '320k',
    String fallback = 'lower',
  }) async {
    await ensureLoaded(source);
    final meta = metadataOf(source.id);
    final declaredRaw = meta?['supportedQualities'];
    final declaredKeys = <String>{};
    if (declaredRaw is List) {
      for (final dq in declaredRaw) {
        final norm = PluginEngine._normalizeQualityKey(dq);
        if (norm != null) declaredKeys.add(norm);
      }
    }

    final musicItem = prepareMusicItem(source, songInfo);

    final tryQs = PluginEngine._musicFreeQualityCandidates(
      preferred,
      fallback,
      declaredKeys,
    );
    var unsupportedQuality = false;
    for (final q in tryQs) {
      try {
        final response = await _callGetMediaSourceWithRetry(
          source.id,
          musicItem,
          q,
        );
        final url = PluginEngine.extractMfPlayableUrl(
          response,
          requestedKey: q,
        );
        if (url != null) return url;
      } catch (e) {
        final msg = e is PluginEngineException ? e.message : e.toString();
        if (isUnsupportedQualityError(msg)) unsupportedQuality = true;
        // 鉴权失效（卡密/401）时剩余档位必然失败，直接终止
        if (PluginEngine.isAuthFailureMessage(msg)) rethrow;
      }
    }

    if (unsupportedQuality) {
      final tried = tryQs.toSet();
      for (final q in PluginEngine._musicFreeNativeCandidates(
        preferred,
        fallback,
        declaredKeys,
      )) {
        if (tried.contains(q)) continue;
        try {
          final response = await _callGetMediaSourceWithRetry(
            source.id,
            musicItem,
            q,
          );
          final url = PluginEngine.extractMfPlayableUrl(
            response,
            requestedKey: q,
          );
          if (url != null) return url;
        } catch (e) {
          AppLog.debug('plugin', '候选音质 $q 获取失败: $e');
        }
      }
    }
    return null;
  }
}
