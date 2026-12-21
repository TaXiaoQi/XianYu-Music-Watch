part of 'plugin_catalog.dart';

extension PluginCatalogImport on PluginCatalogService {
  /// 链接/歌单 ID 精确导入：am importPlaylist → 插件 importMusicSheet →
  /// 五平台宿主兜底。返回 null 表示该音源无法精确导入此输入。
  /// 供 searchSheets 使用（不落公开搜索）。
  Future<MfSheetItem?> importSheetExact(
    PluginSource source,
    String keyword,
  ) async {
    // am 插件（animemusic/1）歌单导入：importPlaylist 返回真实歌单
    // 名/封面/创建者，优先走它
    final methods = await _availableMethods(source);
    if (methods.contains('importPlaylist')) {
      final raw = await _tryCallRaw(source, 'importPlaylist', [keyword]);
      final sheet = _sheetFromAnimeImport(source, keyword, raw);
      if (sheet != null) return sheet;
    }
    final direct = await _tryCallRawList(source, 'importMusicSheet', [keyword]);
    if (direct.isNotEmpty) {
      return _sheetFromImportedTracks(source, keyword, direct).first;
    }
    // 插件对部分平台歌单解析失败或返回空：宿主兜底
    final kgSheet = await _kgFallbackSheet(source, keyword);
    if (kgSheet != null) return kgSheet;
    final qsSheet = await _qsFallbackSheet(source, keyword);
    if (qsSheet != null) return qsSheet;
    final wySheet = await _wyFallbackSheet(source, keyword);
    if (wySheet != null) return wySheet;
    final txSheet = await _txFallbackSheet(source, keyword);
    if (txSheet != null) return txSheet;
    final kwSheet = await _kwFallbackSheet(source, keyword);
    if (kwSheet != null) return kwSheet;
    final mgSheet = await _mgFallbackSheet(source, keyword);
    if (mgSheet != null) return mgSheet;
    return null;
  }

  Future<List<MfSheetItem>> searchSheets(
    PluginSource source,
    String keyword,
  ) async {
    // 链接/歌单 ID 优先走 importMusicSheet 精确导入：公开搜索会把链接当
    // 关键词，搜出来的全是别人的同名歌单。
    final linkLike = PluginCatalogService.looksLikeSheetLinkOrId(keyword);
    if (linkLike) {
      final exact = await importSheetExact(source, keyword);
      if (exact != null) return [exact];
    }
    for (final type in ['sheet', 'playlist', 'album']) {
      final list = await _tryCallRawList(source, 'search', [keyword, 1, type]);
      if (list.isEmpty) continue;
      final sheets = list
          .map((m) {
            if (type == 'album') m['_isAlbum'] = true;
            return _toSheet(m, source);
          })
          .where((s) => s.title.isNotEmpty)
          .toList();
      if (sheets.isNotEmpty) return sheets;
    }
    if (!linkLike) {
      final rawTracks = await _tryCallRawList(source, 'importMusicSheet', [
        keyword,
      ]);
      if (rawTracks.isNotEmpty) {
        return _sheetFromImportedTracks(source, keyword, rawTracks);
      }
    }
    return const [];
  }

  List<MfSheetItem> _sheetFromImportedTracks(
    PluginSource source,
    String keyword,
    List<Map<String, dynamic>> tracks,
  ) {
    final title = tr('{name}收藏夹', {'name': source.name});
    return [
      MfSheetItem(
        id: keyword,
        title: title,
        coverUrl: _extractCover(tracks.first),
        trackCount: tracks.length,
        platform: source.name,
        pluginId: source.id,
        raw: {'id': keyword, 'title': title, '_importedTracks': tracks},
      ),
    ];
  }

  /// 酷狗歌单宿主兜底：插件 importMusicSheet 失败后调用。
  /// 链接类输入直接尝试；纯数字 ID 仅在酷狗系插件下尝试。
  Future<MfSheetItem?> _kgFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        KgSheetImport.isKgKeyword(keyword) ||
        (PluginCatalogService.looksLikeSheetLinkOrId(keyword) &&
            KgSheetImport.isKgSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'kg')) return null;
    final kg = await KgSheetImport.import(keyword);
    if (kg == null || kg.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, kg);
  }

  /// 汽水歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _qsFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        QishuiSheetImport.isQishuiKeyword(keyword) ||
        (PluginCatalogService.looksLikeSheetLinkOrId(keyword) &&
            QishuiSheetImport.isQishuiSource(source.name, source.sources));
    // 内置兜底仅在存在启用的汽水相关插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'qishui')) return null;
    final qs = await QishuiSheetImport.import(keyword);
    if (qs == null || qs.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, qs);
  }

  /// 网易云歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _wyFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        WySheetImport.isWyKeyword(keyword) ||
        (PluginCatalogService.looksLikeSheetLinkOrId(keyword) &&
            WySheetImport.isWySource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'wy')) return null;
    final wy = await WySheetImport.import(keyword);
    if (wy == null || wy.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, wy);
  }

  /// QQ 音乐歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _txFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        TxSheetImport.isTxKeyword(keyword) ||
        (PluginCatalogService.looksLikeSheetLinkOrId(keyword) &&
            TxSheetImport.isTxSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'tx')) return null;
    final tx = await TxSheetImport.import(keyword);
    if (tx == null || tx.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, tx);
  }

  /// 酷我歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _kwFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        KwSheetImport.isKwKeyword(keyword) ||
        (PluginCatalogService.looksLikeSheetLinkOrId(keyword) &&
            KwSheetImport.isKwSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'kw')) return null;
    final kw = await KwSheetImport.import(keyword);
    if (kw == null || kw.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, kw);
  }

  /// 咪咕歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _mgFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        MgSheetImport.isMgKeyword(keyword) ||
        (PluginCatalogService.looksLikeSheetLinkOrId(keyword) &&
            MgSheetImport.isMgSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'mg')) return null;
    final mg = await MgSheetImport.import(keyword);
    if (mg == null || mg.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, mg);
  }

  Future<MfSheetItem> _hostImportSheetItem(
    PluginSource source,
    String keyword,
    HostSheetImportResult result,
  ) async {
    final songs = result.tracks
        .map((e) => mfItemToSearchResult(e, source))
        .where((r) => r.name.isNotEmpty)
        .toList();
    final title = result.name.isNotEmpty
        ? result.name
        : tr('{name}收藏夹', {'name': source.name});
    return MfSheetItem(
      id: keyword,
      title: title,
      artist: result.author,
      coverUrl: result.cover.isNotEmpty
          ? result.cover
          : (result.tracks.isNotEmpty
                ? _extractCover(result.tracks.first)
                : null),
      trackCount: songs.isNotEmpty ? songs.length : result.tracks.length,
      platform: source.name,
      pluginId: source.id,
      raw: {'id': keyword, 'title': title, '_importedTracks': result.tracks},
    );
  }

  /// 宿主侧歌单兜底导入（歌单源更新链路用）：
  /// 酷狗→汽水→网易云→QQ→酷我→咪咕依次尝试（新四平台按来源门槛收敛数字 ID 歧义）。
  /// 返回原始曲目 map。
  Future<List<Map<String, dynamic>>> importHostSheetRaw(
    PluginSource source,
    String urlLike,
  ) async {
    // 内置 lx 兜底仅在对应平台有启用插件时可用（无插件不兜底）
    final kg = hasEnabledLxPluginFor(sources, 'kg')
        ? await KgSheetImport.import(urlLike)
        : null;
    if (kg != null && kg.tracks.isNotEmpty) {
      final songs = kg.tracks
          .map((e) => mfItemToSearchResult(e, source))
          .where((r) => r.name.isNotEmpty)
          .toList();
      if (songs.isNotEmpty) return kg.tracks;
    }
    final qs = hasEnabledLxPluginFor(sources, 'qishui')
        ? await QishuiSheetImport.import(urlLike)
        : null;
    if (qs != null && qs.tracks.isNotEmpty) {
      final songs = qs.tracks
          .map((e) => mfItemToSearchResult(e, source))
          .where((r) => r.name.isNotEmpty)
          .toList();
      if (songs.isNotEmpty) return qs.tracks;
    }
    if ((WySheetImport.isWyKeyword(urlLike) ||
            WySheetImport.isWySource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'wy')) {
      final wy = await WySheetImport.import(urlLike);
      if (wy != null && wy.tracks.isNotEmpty) {
        final songs = wy.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return wy.tracks;
      }
    }
    if ((TxSheetImport.isTxKeyword(urlLike) ||
            TxSheetImport.isTxSource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'tx')) {
      final tx = await TxSheetImport.import(urlLike);
      if (tx != null && tx.tracks.isNotEmpty) {
        final songs = tx.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return tx.tracks;
      }
    }
    if ((KwSheetImport.isKwKeyword(urlLike) ||
            KwSheetImport.isKwSource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'kw')) {
      final kw = await KwSheetImport.import(urlLike);
      if (kw != null && kw.tracks.isNotEmpty) {
        final songs = kw.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return kw.tracks;
      }
    }
    if ((MgSheetImport.isMgKeyword(urlLike) ||
            MgSheetImport.isMgSource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'mg')) {
      final mg = await MgSheetImport.import(urlLike);
      if (mg != null && mg.tracks.isNotEmpty) {
        final songs = mg.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return mg.tracks;
      }
    }
    return const [];
  }

  /// am importPlaylist 返回 {id,title,cover,creator,desc,total,list}，
  /// 曲目结构同 search；用真实歌单元数据包成单一导入结果
  MfSheetItem? _sheetFromAnimeImport(
    PluginSource source,
    String keyword,
    dynamic raw,
  ) {
    if (raw is! Map) return null;
    final list = raw['list'];
    if (list is! List || list.isEmpty) return null;
    final tracks = list
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    final title = (raw['title'] ?? '').toString().trim();
    final total = _toInt(raw['total']) ?? 0;
    return MfSheetItem(
      id: keyword,
      title: title.isNotEmpty ? title : tr('{name}歌单', {'name': source.name}),
      artist: (raw['creator'] ?? '').toString(),
      coverUrl: (raw['cover'] ?? '').toString(),
      trackCount: total > 0 ? total : tracks.length,
      platform: source.name,
      pluginId: source.id,
      raw: {'id': keyword, 'title': title, '_importedTracks': tracks},
    );
  }
}
