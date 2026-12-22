import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../i18n/i18n.dart';
import '../../plugin/plugin_catalog.dart';
import '../../plugin/plugin_provider.dart';
import '../../sync/playlist_source_service.dart';
import '../../sync/playlist_store.dart';
import '../common/full_dialog.dart';
import '../common/watch_toast.dart';

/// 从源端（插件歌单）更新歌单（UI 编排）：
/// 1. 用导入时记录的来源重新拉取源端歌曲；
/// 2. 与本地对比得出新增 / 移除；
/// 3. 有移除时全屏弹窗让用户选择「仅添加」或「完全同步」；
///    手动添加的歌曲（addedInApp）不参与删除。
/// 返回更新后的歌单；无变化或中断时返回 null。
Future<CloudPlaylist?> updatePlaylistFromSource(
  BuildContext context,
  WidgetRef ref,
  CloudPlaylist playlist,
) async {
  final sources = ref.read(pluginManagerProvider).sources;
  final pluginId = playlist.sourcePluginId ?? '';
  final source = sources
      .where((s) => s.id == pluginId && s.enabled)
      .firstOrNull;
  if (source == null) {
    showWatchToast(context, tr('音源插件未安装或未启用，无法更新'));
    return null;
  }

  final List<CloudSong> sourceSongs;
  try {
    final engine = await ref.read(pluginEngineProvider.future);
    final catalog = PluginCatalogService(
      engine,
      ref.read(pluginManagerProvider).sources,
    );
    sourceSongs = await fetchPlaylistSourceSongs(catalog, source, playlist);
  } catch (e) {
    if (context.mounted) {
      showWatchToast(context, tr('获取源歌单失败：{e}', {'e': e}));
    }
    return null;
  }
  if (sourceSongs.isEmpty) {
    if (context.mounted) showWatchToast(context, tr('源端歌单为空或获取失败'));
    return null;
  }

  final diff = diffPlaylistSource(playlist, sourceSongs);
  if (diff.addCount == 0 && diff.removeCount == 0) {
    if (context.mounted) showWatchToast(context, tr('已是最新，与源端一致'));
    return null;
  }

  var fullSync = false;
  if (diff.removeCount > 0) {
    if (!context.mounted) return null;
    final mode = await _showSyncModeDialog(
      context,
      diff.addCount,
      diff.removeCount,
    );
    if (mode == null || !context.mounted) return null;
    fullSync = mode == 'full';
  }

  final updated = await applyPlaylistSourceSync(
    playlist,
    sourceSongs: sourceSongs,
    fullSync: fullSync,
  );
  if (context.mounted) {
    showWatchToast(
      context,
      fullSync
          ? tr('已完全同步：新增 {n} 首，移除 {m} 首', {
              'n': diff.addCount,
              'm': diff.removeCount,
            })
          : tr('已新增 {n} 首歌曲', {'n': diff.addCount}),
    );
  }
  return updated;
}

/// 同步模式选择，腕上端使用全屏弹窗。
Future<String?> _showSyncModeDialog(
  BuildContext context,
  int addCount,
  int removeCount,
) {
  return showFullPicker<String>(
    context,
    title: tr('检测到源端歌单更新'),
    options: [
      ('add', tr('仅添加 {n} 首新歌', {'n': addCount})),
      ('full', tr('完全同步（移除 {m} 首）', {'m': removeCount})),
    ],
  );
}
