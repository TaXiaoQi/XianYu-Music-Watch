part of 'plugin_engine.dart';

extension PluginEngineMedia on PluginEngine {
  /// mf 协议歌曲条目归一化：rawData 展开、platform/title/artist/id 补齐。
  /// mf 与 baka 两条 arm 共用的宿主设施（本方法不含任何 baka 分支）。
  Map<String, dynamic> prepareMusicItem(
    PluginSource source,
    Map<String, dynamic> songInfo,
  ) => normalizePluginMusicItem(source.name, songInfo);

  Future<ResolvedMediaUrl?> getMusicFreeUrl(
    PluginSource source,
    Map<String, dynamic> songInfo, {
    String preferred = '320k',
    String fallback = 'lower',
  }) async {
    final loaded = await ensureLoaded(source);
    if (loaded == null) return null;
    final meta = metadataOf(source.id);
    final declaredRaw = meta?['supportedQualities'];
    final declaredKeys = <String>{};
    if (declaredRaw is List) {
      for (final dq in declaredRaw) {
        final norm = PluginEngine._normalizeQualityKey(dq);
        if (norm != null) declaredKeys.add(norm);
      }
    }

    return resolvePluginMusicFreeMediaUrl(
      pluginName: source.id,
      call: call,
      buildMusicItem: () => prepareMusicItem(source, songInfo),
      declaredKeys: declaredKeys,
      preferred: preferred,
      fallback: fallback,
      qualityCandidates: PluginEngine._musicFreeQualityCandidates,
      nativeCandidates: (preferred, fallback, declaredKeys) async =>
          PluginEngine._musicFreeNativeCandidates(
            preferred,
            fallback,
            declaredKeys,
          ),
      extractPlayableUrl: PluginEngine.extractMfPlayableUrl,
      isUnsupportedQualityError: isUnsupportedQualityError,
      isAuthFailure: _PluginAuthCircuit.isAuthFailureMessage,
      logDebug: (msg) => AppLog.debug('plugin', '${source.name} $msg'),
    );
  }
}
