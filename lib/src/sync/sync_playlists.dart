part of 'sync_provider.dart';

extension _SyncPlaylists on SyncNotifier {
  // ─── 歌单（只读下载）────────────────────────────────────

  Future<void> _syncPlaylistsDownload() async {
    final data = await _action('file_sync_download', {'user_id': _ciyuanxiId});
    final cloud = (jsonListOrNull(data['playlists']) ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    final playlists = <CloudPlaylist>[];
    for (final pl in cloud) {
      final songs = (jsonListOrNull(pl['songs']) ?? const [])
          .whereType<Map>()
          .map((e) => CloudSong.fromJson(e.cast<String, dynamic>()))
          .toList();
      final deleted = (jsonListOrNull(pl['deletedSongPaths']) ?? const [])
          .whereType<String>()
          .toSet();
      final visible = songs
          .where((s) => s.path.isNotEmpty && !deleted.contains(s.path))
          .toList();
      if (visible.isEmpty) continue;
      final raw = pl['sourceRaw'];
      playlists.add(
        CloudPlaylist(
          cloudId: (pl['cloudId'] ?? pl['id'] ?? '').toString(),
          name: (pl['name'] ?? tr('未命名歌单')).toString(),
          songs: visible,
          sourcePluginId:
              jsonStringOrNull(pl['sourcePluginId'])?.isNotEmpty == true
              ? jsonString(pl['sourcePluginId'])
              : null,
          sourceUrl: jsonStringOrNull(pl['sourceUrl'])?.isNotEmpty == true
              ? jsonString(pl['sourceUrl'])
              : null,
          sourceRaw: raw is Map ? raw.cast<String, dynamic>() : null,
        ),
      );
    }
    await CloudPlaylistStore.saveAll(playlists);
  }
}
