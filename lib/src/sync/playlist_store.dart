import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import '../core/json_parse.dart';

/// 云歌单歌曲模型。
class CloudSong {
  final String path;
  final String title;
  final String artist;
  final String album;
  final int durationSec;
  final String? coverUrl;
  final String pluginId;
  final String source;
  final String format;
  final Map<String, dynamic> musicInfo;
  final bool addedInApp;

  const CloudSong({
    required this.path,
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationSec = 0,
    this.coverUrl,
    this.pluginId = '',
    this.source = '',
    this.format = '',
    this.musicInfo = const {},
    this.addedInApp = false,
  });

  bool get isOnline =>
      pluginId.isNotEmpty ||
      path.startsWith('lx://') ||
      path.startsWith('plugin://') ||
      path.startsWith('http://') ||
      path.startsWith('https://');

  factory CloudSong.fromJson(Map<String, dynamic> j) {
    final rawPath =
        jsonStringOrNull(j['localPath']) ?? jsonStringOrNull(j['path']) ?? '';
    final musicInfo = j['musicInfo'] is Map
        ? jsonMapFrom(j['musicInfo'])
        : const <String, dynamic>{};
    return CloudSong(
      path: rawPath,
      title: (j['title'] ?? j['name'] ?? '').toString(),
      artist: (j['artist'] ?? '').toString(),
      album: (j['album'] ?? '').toString(),
      durationSec: ((jsonNumOrNull(j['duration']) ?? 0) / 1000).round(),
      coverUrl: jsonStringOrNull(j['coverUrl'])?.isNotEmpty == true
          ? jsonString(j['coverUrl'])
          : null,
      pluginId: (j['pluginId'] ?? '').toString(),
      source: (j['source'] ?? '').toString(),
      format: (j['format'] ?? '').toString(),
      musicInfo: musicInfo,
      addedInApp: j['addedInApp'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'path': path,
    'title': title,
    'artist': artist,
    'album': album,
    'duration': durationSec,
    'coverUrl': coverUrl,
    'pluginId': pluginId,
    'source': source,
    'format': format,
    'musicInfo': musicInfo,
    'addedInApp': addedInApp,
  };
}

/// 云歌单模型。
class CloudPlaylist {
  final String cloudId;
  final String name;
  final List<CloudSong> songs;
  final String? sourcePluginId;
  final String? sourceUrl;
  final Map<String, dynamic>? sourceRaw;

  const CloudPlaylist({
    required this.cloudId,
    required this.name,
    required this.songs,
    this.sourcePluginId,
    this.sourceUrl,
    this.sourceRaw,
  });

  bool get hasSource =>
      (sourcePluginId ?? '').isNotEmpty ||
      (sourceUrl ?? '').isNotEmpty ||
      (sourceRaw ?? {}).isNotEmpty;

  CloudPlaylist copyWith({
    String? cloudId,
    String? name,
    List<CloudSong>? songs,
  }) => CloudPlaylist(
    cloudId: cloudId ?? this.cloudId,
    name: name ?? this.name,
    songs: songs ?? this.songs,
    sourcePluginId: sourcePluginId,
    sourceUrl: sourceUrl,
    sourceRaw: sourceRaw,
  );

  factory CloudPlaylist.fromJson(Map<String, dynamic> j) {
    final raw = j['sourceRaw'];
    return CloudPlaylist(
      cloudId: (j['cloudId'] ?? '').toString(),
      name: (j['name'] ?? '未命名歌单').toString(),
      sourcePluginId: jsonStringOrNull(j['sourcePluginId'])?.isNotEmpty == true
          ? jsonString(j['sourcePluginId'])
          : null,
      sourceUrl: jsonStringOrNull(j['sourceUrl'])?.isNotEmpty == true
          ? jsonString(j['sourceUrl'])
          : null,
      sourceRaw: raw is Map ? raw.cast<String, dynamic>() : null,
      songs: (jsonListOrNull(j['songs']) ?? const [])
          .whereType<Map>()
          .map((e) => CloudSong.fromJson(e.cast<String, dynamic>()))
          .where((s) => s.path.isNotEmpty)
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'cloudId': cloudId,
    'name': name,
    'songs': songs.map((e) => e.toJson()).toList(),
    if (sourcePluginId != null) 'sourcePluginId': sourcePluginId,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
    if (sourceRaw != null) 'sourceRaw': sourceRaw,
  };
}

/// 云歌单本地持久化存储。
class CloudPlaylistStore {
  static const _key = 'xianyu_watch_cloud_playlists_v1';

  /// [failOnCorrupt] 为 true 时损坏的 JSON 会抛出异常（歌单页用于展示错误态
  /// 并引导用户从备份恢复）；默认保持旧行为返回空列表，避免影响同步/备份链路。
  static Future<List<CloudPlaylist>> loadAll({
    bool failOnCorrupt = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    // 返回可变列表：调用方（备份导入）会在其上做去重合并
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = decodeJsonList(raw);
      return list
          .whereType<Map>()
          .map((e) => CloudPlaylist.fromJson(e.cast<String, dynamic>()))
          .toList();
    } catch (_) {
      // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
      if (failOnCorrupt) rethrow;
      return const [];
    }
  }

  static Future<void> saveAll(List<CloudPlaylist> playlists) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(playlists.map((e) => e.toJson()).toList()),
    );
  }

  /// 定位歌单在 [all] 中的下标。
  ///
  /// 优先按非空 `cloudId` 精确匹配；历史备份恢复的歌单可能没有
  /// `cloudId`（空串），此时仅在 [target.cloudId] 为空时按唯一歌单名回落，
  /// 避免所有空 id 歌单互相覆盖第一条。
  static int resolveIndex(List<CloudPlaylist> all, CloudPlaylist target) {
    if (target.cloudId.isNotEmpty) {
      return all.indexWhere((p) => p.cloudId == target.cloudId);
    }
    final byName = <int>[
      for (var i = 0; i < all.length; i++)
        if (all[i].name == target.name) i,
    ];
    return byName.length == 1 ? byName.first : -1;
  }
}
