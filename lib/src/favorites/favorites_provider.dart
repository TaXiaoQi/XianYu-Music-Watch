import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../core/json_parse.dart';

/// 本地收藏条目：既描述本地文件歌曲，也可携带在线歌曲 JSON/音质/来源，
/// 用于收藏页离线展示与后续重新解析播放。
class FavoriteEntry {
  final String path;
  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final String? coverPath;
  final String? coverUrl;
  final String? onlineSongJson;
  final String? onlineQuality;
  final String? source;
  final String? onlineInfoJson;
  final int addedAt;

  const FavoriteEntry({
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    this.durationMs = 0,
    this.coverPath,
    this.coverUrl,
    this.onlineSongJson,
    this.onlineQuality,
    this.source,
    this.onlineInfoJson,
    required this.addedAt,
  });

  /// 序列化为可持久化/备份的 JSON 对象。
  Map<String, dynamic> toJson() => {
    'path': path,
    'title': title,
    'artist': artist,
    'album': album,
    'durationMs': durationMs,
    'coverPath': coverPath,
    'coverUrl': coverUrl,
    'onlineSongJson': onlineSongJson,
    'onlineQuality': onlineQuality,
    'source': source,
    'onlineInfoJson': onlineInfoJson,
    'addedAt': addedAt,
  };

  /// 从持久化 JSON 还原；缺失字段使用空串/0 兜底，兼容旧版本数据。
  factory FavoriteEntry.fromJson(Map<String, dynamic> j) => FavoriteEntry(
    path: jsonStringOrNull(j['path']) ?? '',
    title: jsonStringOrNull(j['title']) ?? '',
    artist: jsonStringOrNull(j['artist']) ?? '',
    album: jsonStringOrNull(j['album']) ?? '',
    durationMs: jsonNumOrNull(j['durationMs'])?.toInt() ?? 0,
    coverPath: jsonStringOrNull(j['coverPath']),
    coverUrl: jsonStringOrNull(j['coverUrl']),
    onlineSongJson: jsonStringOrNull(j['onlineSongJson']),
    onlineQuality: jsonStringOrNull(j['onlineQuality']),
    source: jsonStringOrNull(j['source']),
    onlineInfoJson: jsonStringOrNull(j['onlineInfoJson']),
    addedAt: jsonNumOrNull(j['addedAt'])?.toInt() ?? 0,
  );
}

/// 收藏状态快照，同时维护路径索引以支持播放页 O(1) 红心判断。
class FavoritesState {
  FavoritesState({this.entries = const []})
    : _paths = {for (final e in entries) e.path};

  final List<FavoriteEntry> entries;
  final Set<String> _paths;

  /// O(1) 判定（播放页每个进度 tick 都会查询红心状态）
  bool contains(String path) => _paths.contains(path);
}

/// 收藏管理器：负责本地加载、串行持久化、数量上限裁剪与云同步触发。
class FavoritesManager extends StateNotifier<FavoritesState> {
  FavoritesManager() : super(FavoritesState()) {
    unawaited(_load());
  }

  static const _key = 'xianyu_watch_favorites_v1';
  static const _maxEntries = 2000;

  Future<void> _persistQueue = Future<void>.value();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return;
      final list = decodeJsonList(raw);
      final entries =
          list
              .whereType<Map>()
              .map((e) => FavoriteEntry.fromJson(e.cast<String, dynamic>()))
              .where((e) => e.path.isNotEmpty)
              .toList()
            ..sort((a, b) => b.addedAt.compareTo(a.addedAt));
      if (state.entries.isEmpty) {
        state = FavoritesState(entries: entries);
      } else {
        // 冷启动加载完成前用户已收藏/改动：合并持久化条目，避免直接丢弃旧收藏
        final have = state.entries.map((e) => e.path).toSet();
        final merged = [
          ...state.entries,
          ...entries.where((e) => !have.contains(e.path)),
        ]..sort((a, b) => b.addedAt.compareTo(a.addedAt));
        if (merged.length > _maxEntries) {
          merged.removeRange(_maxEntries, merged.length);
        }
        state = FavoritesState(entries: merged);
        await _persist();
      }
    } catch (e) {
      AppLog.warn('favorites', '加载本地收藏失败: $e');
    }
  }

  Future<bool> toggle(FavoriteEntry entry) async {
    final exists = state.contains(entry.path);
    final entries = [...state.entries];
    if (exists) {
      entries.removeWhere((e) => e.path == entry.path);
    } else {
      entries.insert(0, entry);
      if (entries.length > _maxEntries) {
        entries.removeRange(_maxEntries, entries.length);
      }
    }
    state = FavoritesState(entries: entries);
    await _persist();
    return !exists;
  }

  Future<bool> addIfAbsent(FavoriteEntry entry) async {
    if (state.contains(entry.path)) return false;
    final entries = [entry, ...state.entries];
    if (entries.length > _maxEntries) {
      entries.removeRange(_maxEntries, entries.length);
    }
    state = FavoritesState(entries: entries);
    await _persist();
    return true;
  }

  Future<int> removeByPaths(Iterable<String> paths) async {
    final remove = paths.toSet();
    final entries = state.entries
        .where((e) => !remove.contains(e.path))
        .toList();
    if (entries.length == state.entries.length) return 0;
    final removed = state.entries.length - entries.length;
    state = FavoritesState(entries: entries);
    await _persist();
    return removed;
  }

  Future<void> _persist() {
    final snapshot = state.entries;
    return _persistQueue = _persistQueue
        .catchError((_) {})
        .then((_) => _write(snapshot))
        .catchError((_) {});
  }

  Future<void> _write(List<FavoriteEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(entries.map((e) => e.toJson()).toList()),
    );
  }
}

final favoritesProvider =
    StateNotifierProvider<FavoritesManager, FavoritesState>(
      (ref) => FavoritesManager(),
    );
