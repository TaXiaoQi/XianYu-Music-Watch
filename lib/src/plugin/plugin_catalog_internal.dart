part of 'plugin_catalog.dart';

extension PluginCatalogInternal on PluginCatalogService {
  // ==================== 内部工具 ====================

  Future<List<PluginSearchResult>> _tryCallList(
    PluginSource source,
    String method,
    List<dynamic> args, {
    int limit = 100,
  }) async {
    final raw = await _tryCallRawList(source, method, args);
    final mapped = raw
        .map((e) => mfItemToSearchResult(e, source))
        .where((r) => r.name.isNotEmpty)
        .toList();
    return mapped.length > limit ? mapped.sublist(0, limit) : mapped;
  }

  Future<dynamic> _tryCallRaw(
    PluginSource source,
    String method,
    List<dynamic> args,
  ) async {
    try {
      return await _call(source, method, args);
    } catch (e) {
      AppLog.debug('plugin', '[catalog] ${source.name}/$method 调用失败: $e');
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> _tryCallRawList(
    PluginSource source,
    String method,
    List<dynamic> args,
  ) async {
    try {
      final result = await _call(source, method, args);
      return extractMfResultList(result);
    } catch (e) {
      AppLog.debug('plugin', '[catalog] ${source.name}/$method 列表调用失败: $e');
      return const [];
    }
  }

  MfSheetItem _toSheet(
    Map<String, dynamic> m,
    PluginSource source, {
    dynamic categoryTitle,
  }) {
    final id = (m['id'] ?? m['albumId'] ?? m['songId'] ?? m['musicId'] ?? '')
        .toString();
    return MfSheetItem(
      id: id,
      title: _stripHtml(m['title'] ?? m['name'] ?? m['album'] ?? ''),
      artist: _stripHtml(
        categoryTitle ?? m['artist'] ?? m['author'] ?? m['singer'] ?? '',
      ),
      coverUrl: _extractCover(m),
      playCount: _toInt(m['playCount'] ?? m['playcount'] ?? m['play_count']),
      trackCount: _toInt(
        m['trackCount'] ?? m['trackcount'] ?? m['track_count'],
      ),
      platform: source.name,
      pluginId: source.id,
      isTopList: m['_isTopList'] == true,
      isAlbum: m['_isAlbum'] == true,
      raw: m,
    );
  }

  MfArtistItem _toArtist(Map<String, dynamic> m, PluginSource source) {
    final id = (m['id'] ?? m['artistId'] ?? '').toString();
    return MfArtistItem(
      id: id,
      name: _stripHtml(m['name'] ?? m['title'] ?? m['artist'] ?? ''),
      avatarUrl: _extractAvatar(m),
      platform: source.name,
      pluginId: source.id,
      raw: m,
    );
  }

  MfAlbumItem _toAlbum(Map<String, dynamic> m, PluginSource source) {
    final id = (m['id'] ?? m['albumId'] ?? m['albumMid'] ?? '').toString();
    return MfAlbumItem(
      id: id,
      name: _stripHtml(m['title'] ?? m['name'] ?? m['album'] ?? ''),
      artist: _extractArtistText(m),
      coverUrl: _extractCover(m),
      platform: source.name,
      pluginId: source.id,
      raw: m,
    );
  }
}
