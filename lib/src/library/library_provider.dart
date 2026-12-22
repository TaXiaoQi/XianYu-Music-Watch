import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_parse.dart';
import '../core/settings.dart';
import '../player/player_provider.dart';
import '../rust/api.dart';

/// 本地曲库歌曲模型。
class Song {
  final String path;
  final String title;
  final String artist;
  final String album;
  final String albumKey;
  final int duration;
  final String format;
  final String? coverThumbPath;
  const Song({
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumKey,
    required this.duration,
    required this.format,
    this.coverThumbPath,
  });

  factory Song.fromJson(Map<String, dynamic> j) => Song(
    path: jsonStringOrNull(j['path']) ?? '',
    title: jsonStringOrNull(j['title']) ?? '',
    artist: jsonStringOrNull(j['artist']) ?? '',
    album: jsonStringOrNull(j['album']) ?? '',
    albumKey: jsonStringOrNull(j['album_key']) ?? '',
    duration: jsonNumOrNull(j['duration'])?.toInt() ?? 0,
    format: jsonStringOrNull(j['format']) ?? '',
    coverThumbPath: jsonStringOrNull(j['cover_thumb_path']),
  );

  QueueItem toQueueItem() => QueueItem(
    path: path,
    title: title,
    artist: artist,
    album: album,
    durationMs: duration * 1000,
    coverPath: coverThumbPath,
  );
}

/// 本地曲库歌手聚合信息。
class ArtistInfo {
  final int id;
  final String name;
  final int count;
  final String? avatarPath;
  final String firstSongPath;
  const ArtistInfo({
    required this.id,
    required this.name,
    required this.count,
    this.avatarPath,
    this.firstSongPath = '',
  });

  factory ArtistInfo.fromJson(Map<String, dynamic> j) => ArtistInfo(
    id: jsonNumOrNull(j['id'])?.toInt() ?? 0,
    name: jsonStringOrNull(j['name']) ?? '',
    count: jsonNumOrNull(j['count'])?.toInt() ?? 0,
    avatarPath: jsonStringOrNull(j['avatar_path'] ?? j['avatarPath']),
    firstSongPath:
        jsonStringOrNull(j['first_song_path'] ?? j['firstSongPath']) ?? '',
  );
}

/// 本地曲库专辑聚合信息。
class AlbumInfo {
  final String key;
  final String name;
  final int count;
  final String artist;
  final String firstSongPath;
  const AlbumInfo({
    required this.key,
    required this.name,
    required this.count,
    required this.artist,
    required this.firstSongPath,
  });

  factory AlbumInfo.fromJson(Map<String, dynamic> j) => AlbumInfo(
    key: jsonStringOrNull(j['key']) ?? '',
    name: jsonStringOrNull(j['name']) ?? '',
    count: jsonNumOrNull(j['count'])?.toInt() ?? 0,
    artist: jsonStringOrNull(j['artist']) ?? '',
    firstSongPath:
        jsonStringOrNull(j['first_song_path'] ?? j['firstSongPath']) ?? '',
  );
}

/// 本地曲库文件夹树节点数据。
class FolderNodeData {
  final String name;
  final String path;
  final List<FolderNodeData> children;
  final int childCount;
  final int songCount;
  const FolderNodeData({
    required this.name,
    required this.path,
    required this.children,
    required this.childCount,
    this.songCount = 0,
  });

  factory FolderNodeData.fromJson(Map<String, dynamic> j) => FolderNodeData(
    name: jsonStringOrNull(j['name']) ?? '',
    path: jsonStringOrNull(j['path']) ?? '',
    children: (jsonListOrNull(j['children']) ?? [])
        .map((e) => FolderNodeData.fromJson(asJsonMap(e)))
        .toList(),
    childCount:
        jsonNumOrNull(j['child_count'] ?? j['childCount'])?.toInt() ?? 0,
    songCount: jsonNumOrNull(j['song_count'] ?? j['songCount'])?.toInt() ?? 0,
  );
}

/// 本地曲库状态快照（歌曲/目录/歌手/专辑/加载与错误）。
class LibraryState {
  final List<Song> songs;
  final List<String> folders;
  final List<ArtistInfo> artists;
  final List<AlbumInfo> albums;
  final List<FolderNodeData> folderRoot;
  final bool loading;
  final String? error;
  const LibraryState({
    this.songs = const [],
    this.folders = const [],
    this.artists = const [],
    this.albums = const [],
    this.folderRoot = const [],
    this.loading = true,
    this.error,
  });

  LibraryState copyWith({
    List<Song>? songs,
    List<String>? folders,
    List<ArtistInfo>? artists,
    List<AlbumInfo>? albums,
    List<FolderNodeData>? folderRoot,
    bool? loading,
    bool clearError = false,
    String? error,
  }) {
    return LibraryState(
      songs: songs ?? this.songs,
      folders: folders ?? this.folders,
      artists: artists ?? this.artists,
      albums: albums ?? this.albums,
      folderRoot: folderRoot ?? this.folderRoot,
      loading: loading ?? this.loading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// 本地曲库控制器：加载缓存、扫描过滤与播放入队。
class LibraryNotifier extends StateNotifier<LibraryState> {
  LibraryNotifier(this._ref) : super(const LibraryState()) {
    unawaited(load());
  }

  final Ref _ref;

  /// 加载代次：扫描与后台 load 并发时只采纳最新一次结果
  int _loadSeq = 0;

  Future<void> load() async {
    final seq = ++_loadSeq;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final dbPath = await _ref.read(dbPathProvider.future);
      final results = await Future.wait<String>([
        getLibrarySongsCached(dbPath: dbPath),
        getLibraryFolders(dbPath: dbPath),
        getLibraryArtistCatalog(dbPath: dbPath),
        getLibraryAlbumCatalog(dbPath: dbPath),
        getLibraryHierarchy(dbPath: dbPath),
      ]);
      if (seq != _loadSeq) return;
      final songsJson = results[0];
      final foldersJson = results[1];
      final artistsJson = results[2];
      final albumsJson = results[3];
      final treeJson = results[4];
      final folders = decodeJsonList(foldersJson)
          .map((e) => jsonStringOrNull(asJsonMap(e)['path']) ?? '')
          .where((p) => p.isNotEmpty)
          .toList();
      state = LibraryState(
        songs: _parseSongs(songsJson),
        folders: folders,
        artists: decodeJsonList(
          artistsJson,
        ).map((e) => ArtistInfo.fromJson(asJsonMap(e))).toList(),
        albums: decodeJsonList(
          albumsJson,
        ).map((e) => AlbumInfo.fromJson(asJsonMap(e))).toList(),
        folderRoot: decodeJsonList(
          treeJson,
        ).map((e) => FolderNodeData.fromJson(asJsonMap(e))).toList(),
        loading: false,
      );
    } catch (e) {
      if (seq != _loadSeq) return;
      state = state.copyWith(loading: false, error: e.toString());
    }
  }

  List<Song> _parseSongs(String json) =>
      decodeJsonList(json).map((e) => Song.fromJson(asJsonMap(e))).toList();

  Future<void> _reloadSongsFromDb() async {
    try {
      final dbPath = await _ref.read(dbPathProvider.future);
      final songsJson = await getLibrarySongsCached(dbPath: dbPath);
      state = state.copyWith(
        songs: _parseSongs(songsJson),
        loading: false,
        clearError: true,
      );
    } catch (e) {
      AppLog.warn('library', '刷新本地曲库缓存失败: $e');
    }
  }

  static const _formatExtensions = <String, List<String>>{
    'flac': ['flac'],
    'mp3': ['mp3'],
    'wav': ['wav'],
    'aac': ['aac'],
    'm4a': ['m4a', 'm4b', 'mp4'],
    'ogg': ['ogg', 'oga'],
    'opus': ['opus'],
    'aiff': ['aif', 'aiff'],
    'dsf': ['dsf', 'dff'],
    'ape': ['ape'],
    'wv': ['wv'],
    'qmc': [
      'mgg',
      'mgg0',
      'mggl',
      'mflac',
      'mflac0',
      'qmc0',
      'qmc2',
      'qmc3',
      'qmcflac',
      'qmcogg',
    ],
  };

  Future<int> scanAllFolders() async {
    final dbPath = await _ref.read(dbPathProvider.future);
    final settings = _ref.read(settingsProvider).valueOrNull;
    final selectedFormats = settings?.scanFormats ?? kSupportedScanFormats;
    final minDuration = settings?.libraryMinDurationSeconds ?? 0;
    final minFileSizeMb = settings?.libraryMinFileSizeMb ?? 0;
    final minFileSizeBytes = (minFileSizeMb * 1024 * 1024).round();

    final allowed = <String>[
      for (final f in selectedFormats) ...(_formatExtensions[f] ?? [f]),
    ];

    final foldersJson = await getLibraryFolders(dbPath: dbPath);
    final folders = decodeJsonList(foldersJson)
        .map((e) => jsonStringOrNull(asJsonMap(e)['path']) ?? '')
        .where((p) => p.isNotEmpty)
        .toList();

    var total = 0;
    final errors = <String>[];
    for (final folder in folders) {
      try {
        final songsJson = await scanMusicFolder(
          dbPath: dbPath,
          folderPath: folder,
          minimumDurationSeconds: minDuration > 0 ? minDuration : null,
          minimumFileSizeBytes: minFileSizeBytes > 0 ? minFileSizeBytes : null,
          allowedFormats: allowed,
        );
        total += decodeJsonList(songsJson).length;
      } catch (e) {
        errors.add('$folder: $e');
        AppLog.warn('library', '扫描目录失败 $folder: $e');
      }
      await _reloadSongsFromDb();
    }
    await load();
    if (total == 0 && errors.isNotEmpty) {
      throw Exception('扫描失败：${errors.first}');
    }
    return total;
  }

  Future<List<Song>> songsByArtist(String name) async {
    final dbPath = await _ref.read(dbPathProvider.future);
    final pathsJson = await getLibrarySongPathsByArtist(
      dbPath: dbPath,
      artistName: name,
    );
    final paths = decodeJsonList(pathsJson).cast<String>();
    final songsJson = await getLibrarySongsByPaths(
      dbPath: dbPath,
      paths: paths,
    );
    return _parseSongs(songsJson);
  }

  Future<List<Song>> songsByAlbum(String key) async {
    if (!state.loading && state.songs.isNotEmpty) {
      final hit = state.songs.where((s) => s.albumKey == key).toList();
      if (hit.isNotEmpty) return hit;
    }
    final dbPath = await _ref.read(dbPathProvider.future);
    final pathsJson = await getLibrarySongPathsByAlbum(
      dbPath: dbPath,
      albumKey: key,
    );
    final paths = decodeJsonList(pathsJson).cast<String>();
    final songsJson = await getLibrarySongsByPaths(
      dbPath: dbPath,
      paths: paths,
    );
    return _parseSongs(songsJson);
  }

  Future<List<Song>> songsByFolder(String path) async {
    final dbPath = await _ref.read(dbPathProvider.future);
    final pathsJson = await getLibrarySongPathsForFolderView(
      dbPath: dbPath,
      folderPath: path,
      sortMode: 'title',
    );
    final paths = decodeJsonList(pathsJson).cast<String>();
    final songsJson = await getLibrarySongsByPaths(
      dbPath: dbPath,
      paths: paths,
    );
    return _parseSongs(songsJson);
  }

  Future<List<Song>> songsByPaths(List<String> paths) async {
    if (paths.isEmpty) return const [];
    final dbPath = await _ref.read(dbPathProvider.future);
    final songsJson = await getLibrarySongsByPaths(
      dbPath: dbPath,
      paths: paths,
    );
    return _parseSongs(songsJson);
  }

  Future<void> playFrom(int index) async {
    final songs = state.songs;
    if (songs.isEmpty) return;
    await _playList(songs, index);
  }

  Future<void> playList(List<Song> songs, int index) async {
    if (songs.isEmpty) return;
    await _playList(songs, index);
  }

  Future<void> _playList(List<Song> songs, int index) async {
    final items = songs.map((s) => s.toQueueItem()).toList();
    await _ref
        .read(playerProvider.notifier)
        .playQueue(items, startIndex: index);
  }
}

final libraryProvider = StateNotifierProvider<LibraryNotifier, LibraryState>(
  LibraryNotifier.new,
);
