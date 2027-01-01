/// Watch Sync V3 纯映射逻辑：不依赖 Riverpod / SharedPreferences / FRB，
/// 便于单测直接校验跨端 record_id、payload 与曲目去重口径。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../core/json_parse.dart';
import '../favorites/favorites_provider.dart';
import 'playlist_store.dart';

String watchV3Md5Hex(String text) => md5.convert(utf8.encode(text)).toString();

bool isWatchV3OnlinePath(String path) =>
    path.startsWith('lx://') ||
    path.startsWith('plugin://') ||
    path.startsWith('http://') ||
    path.startsWith('https://') ||
    path.startsWith('remote://');

/// 收藏稳定记录 ID：与 Mobile `favoriteV3RecordId` 一致（在线按 path md5，
/// 本地按 trim 后 `title|artist|local` 的 md5）。
String watchFavoriteV3RecordId(String path, String title, String artist) {
  if (isWatchV3OnlinePath(path)) return 'fav_${watchV3Md5Hex(path)}';
  final t = title.trim();
  final a = artist.trim();
  if (t.isNotEmpty || a.isNotEmpty) {
    return 'fav_${watchV3Md5Hex('$t|$a|local')}';
  }
  return 'fav_${watchV3Md5Hex(path)}';
}

Map<String, dynamic> watchFavoriteV3Payload(FavoriteEntry e) => {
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
  'addedAt': e.addedAt,
};

String watchV3PayloadHash(Object? payload) =>
    watchV3Md5Hex(jsonEncode(payload));

/// 云端收藏 payload → 本地 FavoriteEntry；path 为空返回 null。
FavoriteEntry? watchFavoriteFromV3Payload(Map<String, dynamic> item) {
  final path = jsonStringOrNull(item['path']) ?? '';
  if (path.isEmpty) return null;
  final cover = jsonStringOrNull(item['coverUrl']);
  final added = jsonNumOrNull(item['addedAt'])?.toInt() ?? 0;
  return FavoriteEntry(
    path: path,
    title: jsonString(item['title'] ?? item['name'] ?? path.split('/').last),
    artist: jsonStringOrNull(item['artist']) ?? '',
    album: jsonStringOrNull(item['album']) ?? '',
    durationMs: jsonNumOrNull(item['duration'])?.toInt() ?? 0,
    coverUrl: cover != null && cover.isNotEmpty ? cover : null,
    source: jsonStringOrNull(item['source']),
    onlineSongJson: jsonStringOrNull(item['onlineSongJson']),
    onlineQuality: jsonStringOrNull(item['onlineQuality']),
    onlineInfoJson: jsonStringOrNull(item['onlineInfoJson']),
    addedAt: added > 0 ? added : DateTime.now().millisecondsSinceEpoch,
  );
}

/// 歌单元数据 payload（不含 songs；曲目走 playlist_songs 域）。
Map<String, dynamic> watchPlaylistV3Meta(CloudPlaylist p) => {
  'cloudId': p.cloudId,
  'id': p.cloudId,
  'name': p.name,
  'sourcePluginId': p.sourcePluginId,
  'sourceUrl': p.sourceUrl,
  'sourceRaw': p.sourceRaw,
};

/// Core `playlist_song_hash` 同口径：在线 md5(path)，本地 md5(name|artist|local)。
String watchPlaylistSongHash(CloudSong s) {
  if (isWatchV3OnlinePath(s.path)) return watchV3Md5Hex(s.path);
  return watchV3Md5Hex('${s.title}|${s.artist}|local');
}

String watchPlaylistSongV3RecordId(String playlistCloudId, String songHash) {
  final raw = 'ps:$playlistCloudId:$songHash';
  return raw.length <= 191 ? raw : raw.substring(0, 191);
}

Map<String, dynamic> watchPlaylistSongV3Payload(
  String playlistCloudId,
  int index,
  CloudSong s,
) {
  final hash = watchPlaylistSongHash(s);
  return {
    'playlist': playlistCloudId,
    'pos': index,
    'song': {
      'path': s.path,
      'localPath': s.path,
      'title': s.title,
      'name': s.title,
      'artist': s.artist,
      'album': s.album,
      // CloudSong.fromJson 按毫秒解释 duration，这里写毫秒保证往返不漂移
      'duration': s.durationSec * 1000,
      'coverUrl': s.coverUrl,
      'pluginId': s.pluginId,
      'source': s.source,
      'format': s.format,
      'musicInfo': s.musicInfo,
      'addedInApp': s.addedInApp,
      'song_hash': hash,
    },
  };
}

CloudSong? watchCloudSongFromV3(Object? raw) {
  final map = asJsonMapOrNull(raw);
  if (map == null) return null;
  final song = CloudSong.fromJson(map);
  return song.path.isEmpty ? null : song;
}

/// 从 `ps:<cid>:<hash>` 记录 id 解析 songHash（无法解析返回 null）。
String? watchPlaylistSongHashFromRecordId(String recordId) {
  if (!recordId.startsWith('ps:')) return null;
  final idx = recordId.lastIndexOf(':');
  if (idx < 0 || idx + 1 >= recordId.length) return null;
  return recordId.substring(idx + 1);
}

String watchSubscriptionV3RecordId(String url) => 'sub_${watchV3Md5Hex(url)}';

/// settings 域 HLC 比较（与 Core `SyncV3Hlc.localWins` 同规则）：
/// 返回 true 表示 local（本地 ms/deviceId）较新，应保留本地并推送。
bool watchSettingsV3LocalWins({
  required int localMs,
  required String localDeviceId,
  required int remoteMs,
  required String remoteDeviceId,
}) {
  if (localMs != remoteMs) return localMs > remoteMs;
  return localDeviceId.compareTo(remoteDeviceId) > 0;
}
