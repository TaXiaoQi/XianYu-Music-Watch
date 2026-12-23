import 'package:xianyu_client_shared/plugin_catalog_core.dart';
import 'package:xianyu_client_shared/plugin_catalog_service_core.dart';

import '../core/playback_models.dart';
import 'plugin_engine.dart';
import 'plugin_models.dart';

export 'package:xianyu_client_shared/plugin_catalog_core.dart';

/// 插件目录服务（榜单/歌单/搜索/歌手/专辑/封面/导入）。
/// 公共业务编排与委托面在共享包 [PluginCatalogServiceCore] / [PluginCatalogCore]；
/// 本类只保留 Watch 适配注入、同步链接规则与队列项转换。
class PluginCatalogService extends PluginCatalogServiceCore {
  PluginCatalogService(PluginEngine engine, List<PluginSource> sources)
    : super(
        adapter: CallbackPluginCatalogEngineAdapter(
          ensureLoaded: engine.ensureLoaded,
          metadataOf: engine.metadataOf,
          call: (pluginId, method, args, {int timeoutMs = 30000}) =>
              engine.call(pluginId, method, args, timeoutMs: timeoutMs),
          loadSources: engine.store.loadSources,
        ),
        sources: sources,
      );

  /// 同步判断输入是否像歌单分享链接或纯数字歌单 ID（Watch 既有同步签名）。
  static bool looksLikeSheetLinkOrId(String keyword) =>
      looksLikeSheetLinkOrIdFallback(keyword);

  static QueueItem toQueueItem(PluginSource source, PluginSearchResult r) =>
      QueueItem(
        path: 'plugin://${source.id}/${r.songmid}',
        title: r.name,
        artist: r.singer,
        album: r.albumName,
        durationMs: parseIntervalMs(r.interval),
        coverUrl: r.img,
        onlineSongJson: buildPluginCatalogSongJson(source, r),
        onlineQuality: '320k',
      );

  /// Watch 既有签名返回曲目列表（无 isEnd）。
  Future<List<PluginSearchResult>> getAlbumSongs(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async => (await getAlbumSongsWithEnd(
    source,
    item,
    page: page,
  )).songs;
}
