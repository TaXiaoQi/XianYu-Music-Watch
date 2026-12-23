import 'dart:convert';

import 'package:xianyu_client_shared/plugin_catalog_core.dart';
import 'package:xianyu_client_shared/plugin_catalog_service_core.dart';

import '../core/playback_models.dart';
import 'plugin_engine.dart';
import 'plugin_models.dart';

export 'package:xianyu_client_shared/plugin_catalog_core.dart';

class _CatalogEngineAdapter implements PluginCatalogEngineAdapter {
  _CatalogEngineAdapter(this.engine);

  final PluginEngine engine;

  @override
  Future<Map<String, dynamic>?> ensureLoaded(PluginSource source) =>
      engine.ensureLoaded(source);

  @override
  Map<String, dynamic>? metadataOf(String pluginId) =>
      engine.metadataOf(pluginId);

  @override
  Future<dynamic> call(
    String pluginId,
    String method,
    List<dynamic> args, {
    int timeoutMs = 30000,
  }) => engine.call(pluginId, method, args, timeoutMs: timeoutMs);

  @override
  Future<List<PluginSource>> loadSources() => engine.store.loadSources();
}

/// 插件目录服务（榜单/歌单/搜索/歌手/专辑/封面/导入）。
/// 业务编排统一在共享包 [PluginCatalogCore]，本类只保留端专属适配与队列项转换。
class PluginCatalogService {
  final PluginEngine engine;
  final List<PluginSource> sources;

  late final PluginCatalogCore _core = PluginCatalogCore(
    engine: _CatalogEngineAdapter(engine),
    sources: sources,
  );

  PluginCatalogService(this.engine, this.sources);

  List<PluginSource> get musicFreeSources => _core.musicFreeSources;

  List<PluginSource> get lxToplistSources => _core.lxToplistSources;

  /// 同步判断输入是否像歌单分享链接或纯数字歌单 ID（Watch 原有同步签名）。
  static bool looksLikeSheetLinkOrId(String keyword) =>
      looksLikeSheetLinkOrIdFallback(keyword);

  static QueueItem toQueueItem(PluginSource source, PluginSearchResult r) {
    final songJson = jsonEncode({
      'pluginId': source.id,
      'format': source.format.value,
      'musicInfo': r.toJson(),
    });
    return QueueItem(
      path: 'plugin://${source.id}/${r.songmid}',
      title: r.name,
      artist: r.singer,
      album: r.albumName,
      durationMs: parseIntervalMs(r.interval),
      coverUrl: r.img,
      onlineSongJson: songJson,
      onlineQuality: '320k',
    );
  }

  Future<Set<String>> availableMethods(PluginSource source) =>
      _core.availableMethods(source);

  Future<bool> supportsTopLists(PluginSource source) =>
      _core.supportsTopLists(source);

  Future<List<MfSheetItem>> getTopLists(PluginSource source) =>
      _core.getTopLists(source);

  Future<List<PluginSearchResult>> getTopListDetail(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => _core.getTopListDetail(source, item, page: page);

  Future<List<MfSheetItem>> enrichTopListCovers(
    PluginSource source,
    List<MfSheetItem> boards,
  ) => _core.enrichTopListCovers(source, boards);

  Future<List<PluginSearchResult>> getMusicSheetInfo(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => _core.getMusicSheetInfo(source, item, page: page);

  Future<({List<PluginSearchResult> songs, bool? isEnd})>
  getMusicSheetInfoWithEnd(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => _core.getMusicSheetInfoWithEnd(source, item, page: page);

  Future<bool> supportsSheetImport(PluginSource source) =>
      _core.supportsSheetImport(source);

  Future<List<Map<String, dynamic>>> importSheetRaw(
    PluginSource source,
    String urlLike,
  ) => _core.importSheetRaw(source, urlLike);

  Future<List<PluginSearchResult>> importMusicSheet(
    PluginSource source,
    String urlLike,
  ) => _core.importMusicSheet(source, urlLike);

  Future<PluginSearchResult?> importMusicItem(
    PluginSource source,
    String urlLike,
  ) => _core.importMusicItem(source, urlLike);

  Future<MfSheetItem?> importSheetExact(
    PluginSource source,
    String keyword,
  ) => _core.importSheetExact(source, keyword);

  Future<List<MfSheetItem>> searchSheets(
    PluginSource source,
    String keyword,
  ) => _core.searchSheets(source, keyword);

  Future<List<Map<String, dynamic>>> importHostSheetRaw(
    PluginSource source,
    String urlLike,
  ) => _core.importHostSheetRaw(source, urlLike);

  Future<List<MfArtistItem>> searchArtists(
    PluginSource source,
    String keyword,
  ) => _core.searchArtists(source, keyword);

  Future<List<PluginSearchResult>> getArtistWorks(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => _core.getArtistWorks(source, item, page: page);

  Future<List<MfAlbumItem>> getArtistAlbums(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) => _core.getArtistAlbums(source, item, page: page);

  Future<String> getArtistInfo(
    PluginSource source,
    Map<String, dynamic> item,
  ) => _core.getArtistInfo(source, item);

  Future<List<MfAlbumItem>> searchAlbums(
    PluginSource source,
    String keyword,
  ) => _core.searchAlbums(source, keyword);

  /// Watch 既有签名返回曲目列表（无 isEnd）。
  Future<List<PluginSearchResult>> getAlbumSongs(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async => (await _core.getAlbumSongsWithEnd(
    source,
    item,
    page: page,
  )).songs;

  Future<List<PluginSearchResult>> maybeFillQqDurations(
    PluginSource source,
    List<PluginSearchResult> list,
  ) => _core.maybeFillQqDurations(source, list);

  Future<List<PluginSearchResult>> searchMusic(
    PluginSource source,
    String keyword, {
    int limit = 30,
  }) => _core.searchMusic(source, keyword, limit: limit);
}
