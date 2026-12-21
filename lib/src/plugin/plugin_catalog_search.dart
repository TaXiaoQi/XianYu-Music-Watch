part of 'plugin_catalog.dart';

extension PluginCatalogSearch on PluginCatalogService {
  // ==================== 歌手 ====================

  Future<List<MfArtistItem>> searchArtists(
    PluginSource source,
    String keyword,
  ) async {
    final list = await _tryCallRawList(source, 'search', [
      keyword,
      1,
      'artist',
    ]);
    return list
        .map((m) => _toArtist(m, source))
        .where((a) => a.name.isNotEmpty)
        .toList();
  }

  Future<List<PluginSearchResult>> getArtistWorks(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final methods = await _availableMethods(source);
    if (methods.contains('getArtistWorks')) {
      final list = await _tryCallList(source, 'getArtistWorks', [
        item,
        page,
        'music',
      ]);
      if (list.isNotEmpty) return _maybeFillQqDurations(source, list);
    }
    if (page == 1 && methods.contains('search')) {
      final name = _stripHtml(
        item['name'] ?? item['title'] ?? item['artist'] ?? '',
      );
      if (name.isNotEmpty) {
        return _tryCallList(source, 'search', [name, 1, 'music']);
      }
    }
    return const [];
  }

  Future<List<MfAlbumItem>> getArtistAlbums(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final list = await _tryCallRawList(source, 'getArtistWorks', [
      item,
      page,
      'album',
    ]);
    return list
        .map((m) => _toAlbum(m, source))
        .where((a) => a.name.isNotEmpty)
        .toList();
  }

  Future<String> getArtistInfo(
    PluginSource source,
    Map<String, dynamic> item,
  ) async {
    try {
      final methods = await _availableMethods(source);
      if (!methods.contains('getArtistInfo')) return '';
      final info = await _call(source, 'getArtistInfo', [item]);
      if (info is! Map) return '';
      return _extractDescription(info.cast<String, dynamic>());
    } catch (e) {
      AppLog.debug('plugin', '[artist] ${source.name} 获取歌手简介失败: $e');
      return '';
    }
  }

  // ==================== 专辑 ====================

  Future<List<MfAlbumItem>> searchAlbums(
    PluginSource source,
    String keyword,
  ) async {
    final list = await _tryCallRawList(source, 'search', [keyword, 1, 'album']);
    var albums = list.map((m) => _toAlbum(m, source)).toList();
    if (albums.isEmpty && isQqMusicPluginSource(source, _platformOf(source))) {
      final fb = await qqHostAlbumSearchFallback(source, keyword);
      albums = fb.map((m) => _toAlbum(m, source)).toList();
    }
    return albums.where((a) => a.name.isNotEmpty).toList();
  }

  Future<List<PluginSearchResult>> getAlbumSongs(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final methods = await _availableMethods(source);
    if (!methods.contains('getAlbumInfo')) {
      if (methods.contains('search')) {
        final title = _stripHtml(
          item['title'] ?? item['name'] ?? item['album'] ?? '',
        );
        if (title.isNotEmpty) {
          return _tryCallList(source, 'search', [title, 1, 'music']);
        }
      }
      return const [];
    }
    final req = Map<String, dynamic>.from(item);
    final albumMid = req['albumMID'] ?? req['albummid'] ?? req['albumMid'];
    if (albumMid != null && req['albumMID'] == null) {
      req['albumMID'] = albumMid;
    }
    final list = await _tryCallList(source, 'getAlbumInfo', [req, page]);
    if (list.isNotEmpty) return _maybeFillQqDurations(source, list);
    if (isQqMusicPluginSource(source, _platformOf(source))) {
      final mid = (albumMid ?? '').toString();
      if (mid.isNotEmpty) {
        return _maybeFillQqDurations(
          source,
          await qqHostAlbumSongsFallback(source, mid, page: page),
        );
      }
    }
    return const [];
  }

  // ==================== 单曲搜索（MusicFree） ====================

  String? _platformOf(PluginSource source) {
    final meta = engine.metadataOf(source.id);
    final p = meta?['platform'];
    return p is String && p.isNotEmpty ? p : null;
  }

  Future<List<PluginSearchResult>> _maybeFillQqDurations(
    PluginSource source,
    List<PluginSearchResult> list,
  ) async => qqFillSongDurations(source, _platformOf(source), list);

  Future<List<PluginSearchResult>> searchMusic(
    PluginSource source,
    String keyword, {
    int limit = 30,
  }) async {
    final results = await _tryCallList(source, 'search', [
      keyword,
      1,
      'music',
    ], limit: limit);
    if (results.isNotEmpty) return results;
    if (isQqMusicPluginSource(source, _platformOf(source))) {
      return qqHostSearchFallback(source, keyword, limit: limit);
    }
    return results;
  }
}
