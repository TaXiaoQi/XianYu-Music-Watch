part of 'sync_provider.dart';

extension _SyncFavorites on SyncNotifier {
  // ─── 收藏 ───────────────────────────────────────────────

  Future<void> _syncFavoritesDownload() async {
    final data = await _action('favorites_sync_download', {
      'user_id': _ciyuanxiId,
    });
    final favs = (jsonListOrNull(data['favorites']) ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    final deletedPaths = (jsonListOrNull(data['deleted_paths']) ?? const [])
        .whereType<String>()
        .toSet();
    final cloudPaths = favs
        .map((e) => jsonStringOrNull(e['path']) ?? '')
        .where((p) => p.isNotEmpty)
        .toSet();
    final prefs = await SharedPreferences.getInstance();
    final tracked = (prefs.getStringList(SyncNotifier._syncedFavKey) ?? [])
        .toSet();
    final gone = tracked.where((p) => !cloudPaths.contains(p)).toList();
    if (gone.isNotEmpty) {
      await _ref.read(favoritesProvider.notifier).removeByPaths(gone);
      tracked.removeAll(gone);
      await prefs.setStringList(SyncNotifier._syncedFavKey, tracked.toList());
    }
    // 云端删除广播裁剪：其他端删除的收藏真删本地（兜底差集清理：
    // 从未上传、不在 tracked 的本地副本也按账本裁掉），并从 tracked
    // 清除，避免下次上传把已删条目重新推导为 delete_paths（账本复活）
    if (deletedPaths.isNotEmpty) {
      await _ref.read(favoritesProvider.notifier).removeByPaths(deletedPaths);
      final trackedBefore = tracked.length;
      tracked.removeAll(deletedPaths);
      if (tracked.length != trackedBefore) {
        await prefs.setStringList(SyncNotifier._syncedFavKey, tracked.toList());
      }
    }
    // 云端现有收藏记入同步账本：之后在本地删除它们才能在下次上传生成
    // delete_paths，否则会被云端旧数据复活
    final addedTracked = cloudPaths
        .where((p) => !deletedPaths.contains(p) && tracked.add(p))
        .toList();
    if (addedTracked.isNotEmpty) {
      await prefs.setStringList(SyncNotifier._syncedFavKey, tracked.toList());
    }
    if (favs.isEmpty) return;
    final notifier = _ref.read(favoritesProvider.notifier);
    for (final item in favs) {
      final path = jsonStringOrNull(item['path']) ?? '';
      if (path.isEmpty) continue;
      final musicInfo = _asMap(item['musicInfo']);
      var source = jsonStringOrNull(item['source']);
      var onlineInfoJson = jsonStringOrNull(item['onlineInfoJson']);
      final hasMobileJson =
          jsonStringOrNull(item['onlineSongJson'])?.isNotEmpty == true ||
          onlineInfoJson?.isNotEmpty == true;
      if (!hasMobileJson && musicInfo.isNotEmpty) {
        source ??= jsonStringOrNull(musicInfo['source']) ?? _lxSourceOf(path);
        final mi = <String, dynamic>{'source': source, ...musicInfo};
        if (mi['songmid'] == null) mi['songmid'] = _lxSongmidOf(path);
        onlineInfoJson = jsonEncode(mi);
      }
      await notifier.addIfAbsent(
        FavoriteEntry(
          path: path,
          title: (item['title'] ?? item['name'] ?? path.split('/').last)
              .toString(),
          artist: (item['artist'] ?? '').toString(),
          album: (item['album'] ?? '').toString(),
          durationMs: jsonNumOrNull(item['duration'])?.toInt() ?? 0,
          coverUrl: jsonStringOrNull(item['coverUrl'])?.isNotEmpty == true
              ? jsonStringOrNull(item['coverUrl'])
              : _httpCover(musicInfo['img']),
          source: source,
          onlineSongJson: jsonStringOrNull(item['onlineSongJson']),
          onlineQuality: jsonStringOrNull(item['onlineQuality']),
          onlineInfoJson: onlineInfoJson,
          addedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
  }

  Future<void> _syncFavoritesUpload() async {
    final entries = _ref.read(favoritesProvider).entries;
    final payload = entries
        .map(
          (e) => {
            'title': e.title,
            'name': e.title,
            'path': e.path,
            'artist': e.artist,
            'album': e.album,
            'duration': e.durationMs,
            'coverUrl': e.coverUrl,
            'source': e.source,
            'onlineSongJson': e.onlineSongJson,
            'onlineQuality': e.onlineQuality,
            'onlineInfoJson': e.onlineInfoJson,
          },
        )
        .toList();
    final prefs = await SharedPreferences.getInstance();
    final currentPaths = entries.map((e) => e.path).toSet();
    final deletePaths = (prefs.getStringList(SyncNotifier._syncedFavKey) ?? [])
        .where((p) => !currentPaths.contains(p))
        .toList();
    // 收藏全部清空时仍需上传 delete_paths（不能因列表为空提前返回，
    // 否则云端旧收藏会在下次下载时复活）
    if (payload.isEmpty && deletePaths.isEmpty) return;
    await _action('favorites_sync_upload', {
      'user_id': _ciyuanxiId,
      'favorites': payload,
      if (deletePaths.isNotEmpty) 'delete_paths': deletePaths,
      'merge': true,
    });
    await prefs.setStringList(
      SyncNotifier._syncedFavKey,
      currentPaths.toList(),
    );
  }

  // ─── 插件 ───────────────────────────────────────────────
}
