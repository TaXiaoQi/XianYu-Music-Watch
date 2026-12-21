import 'dart:convert';

import '../core/application_logger.dart';
import '../player/player_provider.dart';
import 'plugin_catalog.dart';
import 'plugin_engine.dart';
import 'plugin_models.dart';

/// 插件聚合搜索服务。
class PluginSearchService {
  final PluginEngine engine;
  final List<PluginSource> sources;

  PluginSearchService(this.engine, this.sources);

  Future<List<(PluginSource, List<PluginSearchResult>)>> searchAll(
    String keyword, {
    int limit = 30,
  }) async {
    final results = <(PluginSource, List<PluginSearchResult>)>[];
    final enabled = sources.where((s) => s.enabled).toList();
    final catalog = PluginCatalogService(engine, sources);
    for (final source in enabled) {
      if (source.format.usesMfSandbox) {
        try {
          final items = await catalog.searchMusic(
            source,
            keyword,
            limit: limit,
          );
          if (items.isNotEmpty) results.add((source, items));
        } catch (e) {
          AppLog.debug('plugin', '[search] ${source.name} 搜索失败: $e');
        }
        continue;
      }
      final sourceKeys = source.sources.isEmpty
          ? <String>['default']
          : source.sources;
      final merged = <PluginSearchResult>[];
      for (final key in sourceKeys) {
        try {
          final items = await engine.searchInPlugin(
            source,
            key,
            keyword,
            limit: limit,
          );
          merged.addAll(items);
        } catch (e) {
          AppLog.debug('plugin', '[search] ${source.name}/$key 搜索失败: $e');
        }
      }
      if (merged.isNotEmpty) {
        results.add((source, merged));
      }
    }
    return results;
  }

  QueueItem toQueueItem(PluginSource source, PluginSearchResult r) {
    if (source.format.usesMfSandbox) {
      return PluginCatalogService.toQueueItem(source, r);
    }
    final songJson = jsonEncode({
      'pluginId': source.id,
      'format': 'lx',
      'source': r.source,
      'musicInfo': r.toJson(),
    });
    return QueueItem(
      path: 'lx://${r.source}/${r.songmid}',
      title: r.name,
      artist: r.singer,
      album: r.albumName,
      durationMs: parseIntervalMs(r.interval),
      coverUrl: r.img,
      onlineSongJson: songJson,
      onlineQuality: _bestQuality(r),
      source: r.source,
      onlineInfoJson: jsonEncode(r.toJson()),
    );
  }

  String _bestQuality(PluginSearchResult r) {
    // 汽水(qs) 等源可能上报 hires/spatial 档，优先级扩展为无损系优先
    for (final q in ['flac', 'hires', 'spatial', '320k', '128k']) {
      if (r.types.any((t) => t['type'] == q)) return q;
    }
    return '320k';
  }
}
