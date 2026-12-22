import '../core/json_parse.dart';
import '../plugin/plugin_catalog.dart';
import '../plugin/plugin_models.dart';
import 'playlist_store.dart';

/// 从源端插件拉取歌单歌曲并计算与本地歌单的差异（纯领域编排，无 UI 依赖）。
Future<List<CloudSong>> fetchPlaylistSourceSongs(
  PluginCatalogService catalog,
  PluginSource source,
  CloudPlaylist playlist,
) async {
  final results = <PluginSearchResult>[];
  final raw = playlist.sourceRaw;
  if (raw != null && raw.isNotEmpty) {
    final seen = <String>{};
    var page = 1;
    var maxPageSize = 0;
    final total = jsonNumOrNull(raw['trackCount'])?.toInt() ?? 0;
    while (page <= 50) {
      final result = await catalog.getMusicSheetInfoWithEnd(
        source,
        raw,
        page: page,
      );
      if (result.songs.isEmpty) break;
      final fresh = result.songs.where((r) {
        final key = '${r.songmid}|${r.name}|${r.singer}';
        return seen.add(key);
      }).toList();
      if (fresh.isEmpty) break;
      results.addAll(fresh);
      if (result.isEnd == true) break;
      if (total > 0 && results.length >= total) break;
      if (result.songs.length > maxPageSize) maxPageSize = result.songs.length;
      if (result.songs.length < maxPageSize) break;
      page++;
    }
  }
  if (results.isEmpty) {
    final url = playlist.sourceUrl;
    if (url != null && url.isNotEmpty) {
      results.addAll(await catalog.importMusicSheet(source, url));
    }
    // 插件对酷狗/汽水/网易云/QQ/酷我歌单解析失败：宿主兜底
    if (results.isEmpty && url != null && url.isNotEmpty) {
      final hostTracks = await catalog.importHostSheetRaw(source, url);
      results.addAll(
        hostTracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty),
      );
    }
  }
  return results.map((r) => _cloudSongOf(source, r)).toList();
}

CloudSong _cloudSongOf(PluginSource source, PluginSearchResult r) => CloudSong(
  path: 'plugin://${source.id}/${r.songmid}',
  title: r.name,
  artist: r.singer,
  album: r.albumName,
  durationSec: parseIntervalMs(r.interval) ~/ 1000,
  coverUrl: r.img,
  pluginId: source.id,
  source: r.source,
  format: source.format.value,
  musicInfo: r.toJson(),
);

/// 与移动端 applySourceSync 相同的合并逻辑，落到本地云端歌单快照。
/// 手动添加的歌曲（addedInApp）不参与删除。
Future<CloudPlaylist> applyPlaylistSourceSync(
  CloudPlaylist playlist, {
  required List<CloudSong> sourceSongs,
  required bool fullSync,
}) async {
  final localKeys = playlist.songs.map((s) => s.path).toSet();
  final additions = sourceSongs
      .where((s) => !localKeys.contains(s.path))
      .toList();
  var nextSongs = [...playlist.songs, ...additions];
  if (fullSync) {
    final sourceKeys = sourceSongs.map((s) => s.path).toSet();
    nextSongs = playlist.songs
        .where((s) => s.addedInApp || sourceKeys.contains(s.path))
        .toList();
    final keptKeys = nextSongs.map((s) => s.path).toSet();
    nextSongs = [
      ...nextSongs,
      ...sourceSongs.where((s) => !keptKeys.contains(s.path)),
    ];
  }
  final updated = playlist.copyWith(songs: nextSongs);
  final all = await CloudPlaylistStore.loadAll();
  final index = CloudPlaylistStore.resolveIndex(all, playlist);
  if (index >= 0) {
    all[index] = updated;
    await CloudPlaylistStore.saveAll(all);
  }
  return updated;
}

/// 源端与本地歌单的差异摘要（供 UI 选择同步模式与提示文案）。
class PlaylistSourceDiff {
  const PlaylistSourceDiff({
    required this.sourceSongs,
    required this.addCount,
    required this.removeCount,
  });

  final List<CloudSong> sourceSongs;
  final int addCount;
  final int removeCount;
}

PlaylistSourceDiff diffPlaylistSource(
  CloudPlaylist playlist,
  List<CloudSong> sourceSongs,
) {
  final sourceKeys = sourceSongs.map((s) => s.path).toSet();
  final localKeys = playlist.songs.map((s) => s.path).toSet();
  final addCount = sourceSongs.where((s) => !localKeys.contains(s.path)).length;
  final removeCount = playlist.songs
      .where((s) => !s.addedInApp && !sourceKeys.contains(s.path))
      .length;
  return PlaylistSourceDiff(
    sourceSongs: sourceSongs,
    addCount: addCount,
    removeCount: removeCount,
  );
}
