import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../sync/settings_sync.dart';
import 'settings_backend.dart';

const kSupportedScanFormats = [
  'flac',
  'mp3',
  'wav',
  'aac',
  'm4a',
  'ogg',
  'opus',
  'aiff',
  'dsf',
  'dff',
  'ape',
  'wv',
  'qmc',
];

List<String> _mergeScanFormats(List<String>? saved) {
  if (saved == null) return kSupportedScanFormats;
  return saved;
}

/// 功能页入口 id 与默认顺序（当前磁盘默认：账号 → 每日推荐 → 音源榜单 →
/// 收藏 → 歌单 → 本地音乐 → 搜索 → 设置；对齐桌面端「侧边栏管理」的
/// DEFAULT_SIDEBAR_ORDER 设计）
const kDefaultHubEntryOrder = <String>[
  'account',
  'daily',
  'toplist',
  'favorites',
  'playlists',
  'local',
  'search',
  'settings',
];

/// 归一化已保存的功能页顺序（与桌面端 normalizeSidebarOrder 同策略）：
/// 非列表/为空回落默认；未知 id、重复 id 丢弃；缺失 id 按默认相对顺序
/// 追加末尾（新增入口默认排在最后）
List<String> normalizeHubEntryOrder(List<String>? saved) {
  if (saved == null || saved.isEmpty) {
    return List<String>.from(kDefaultHubEntryOrder);
  }
  final known = kDefaultHubEntryOrder.toSet();
  final seen = <String>{};
  final result = <String>[];
  for (final id in saved) {
    if (!known.contains(id) || !seen.add(id)) continue;
    result.add(id);
  }
  for (final id in kDefaultHubEntryOrder) {
    if (!seen.contains(id)) result.add(id);
  }
  return result;
}

class AppSettings {
  const AppSettings({
    this.volume = 1.0,
    this.playMode = 0,
    this.playbackSpeed = 1.0,
    this.keepScreenOn = true,
    this.libraryMinDurationSeconds = 0,
    this.libraryMinFileSizeMb = 0,
    this.scanFormats = kSupportedScanFormats,
    this.watchLinkageEnabled = true,
    this.onlineQuality = '320k',
    this.showLyricsTranslation = true,
    this.lyricFontSize = 1,
    this.lyricOffsetMs = 0,
    this.onlineFailureBehavior = 'autoswitch',
    this.streamCacheSizeMB = 200,
    this.autoResumeAfterInterruption = true,
    this.showRealQualitySizes = false,
    this.language = 'system',
    this.hubEntryOrder = kDefaultHubEntryOrder,
  });

  final double volume;
  final int playMode;

  final double playbackSpeed;
  final bool keepScreenOn;
  final int libraryMinDurationSeconds;

  /// 曲库最小文件大小（MB），0 表示不按体积过滤。
  final double libraryMinFileSizeMb;
  final List<String> scanFormats;

  final bool watchLinkageEnabled;

  final String onlineQuality;

  final bool showLyricsTranslation;

  final int lyricFontSize;

  final int lyricOffsetMs;

  final String onlineFailureBehavior;

  final int streamCacheSizeMB;

  final bool autoResumeAfterInterruption;

  /// 音质菜单真实体积探测+全档位预解析开关（默认关：仅按需解析，
  /// 避免每首歌对音源多发 5~8 次请求）
  final bool showRealQualitySizes;

  /// 'system' | 'zhCN' | 'zhTW' | 'en'
  final String language;

  /// 功能页（独立模式首页）入口显示顺序，元素为 kDefaultHubEntryOrder 的 id
  final List<String> hubEntryOrder;

  AppSettings copyWith({
    double? volume,
    int? playMode,
    double? playbackSpeed,
    bool? keepScreenOn,
    int? libraryMinDurationSeconds,
    double? libraryMinFileSizeMb,
    List<String>? scanFormats,
    bool? watchLinkageEnabled,
    String? onlineQuality,
    bool? showLyricsTranslation,
    int? lyricFontSize,
    int? lyricOffsetMs,
    String? onlineFailureBehavior,
    int? streamCacheSizeMB,
    bool? autoResumeAfterInterruption,
    bool? showRealQualitySizes,
    String? language,
    List<String>? hubEntryOrder,
  }) {
    return AppSettings(
      volume: volume ?? this.volume,
      playMode: playMode ?? this.playMode,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      libraryMinDurationSeconds:
          libraryMinDurationSeconds ?? this.libraryMinDurationSeconds,
      libraryMinFileSizeMb:
          libraryMinFileSizeMb ?? this.libraryMinFileSizeMb,
      scanFormats: scanFormats ?? this.scanFormats,
      watchLinkageEnabled: watchLinkageEnabled ?? this.watchLinkageEnabled,
      onlineQuality: onlineQuality ?? this.onlineQuality,
      showLyricsTranslation:
          showLyricsTranslation ?? this.showLyricsTranslation,
      lyricFontSize: lyricFontSize ?? this.lyricFontSize,
      lyricOffsetMs: lyricOffsetMs ?? this.lyricOffsetMs,
      onlineFailureBehavior:
          onlineFailureBehavior ?? this.onlineFailureBehavior,
      streamCacheSizeMB: streamCacheSizeMB ?? this.streamCacheSizeMB,
      autoResumeAfterInterruption:
          autoResumeAfterInterruption ?? this.autoResumeAfterInterruption,
      showRealQualitySizes:
          showRealQualitySizes ?? this.showRealQualitySizes,
      language: language ?? this.language,
      hubEntryOrder: hubEntryOrder ?? this.hubEntryOrder,
    );
  }
}

class SettingsNotifier extends AsyncNotifier<AppSettings> {
  Future<AppSettings>? _buildFuture;

  Future<AppSettings> _current() async {
    final v = state.valueOrNull;
    if (v != null) return v;
    final f = _buildFuture;
    if (f != null) return f;
    return const AppSettings();
  }

  @override
  Future<AppSettings> build() {
    final f = _doBuild();
    _buildFuture = f;
    return f;
  }

  Future<AppSettings> _doBuild() async {
    // 统一后端优先：core settings_kv 有数据时用适配视图跑同一 getX 链；
    // 否则走本端 prefs 并后台迁移进后端
    final kvDoc = await loadKvBackend();
    final SettingsPrefsReader r;
    SharedPreferences? legacy;
    if (kvDoc != null) {
      r = KvPrefsReader(kvDoc);
    } else {
      legacy = await SharedPreferences.getInstance();
      r = PrefsReader(legacy);
      unawaited(migratePrefsIntoKvBackend(legacy));
    }
    return AppSettings(
      volume: r.getDouble('volume') ?? 1.0,
      playMode: r.getInt('playMode') ?? 0,
      playbackSpeed: r.getDouble('playbackSpeed') ?? 1.0,
      keepScreenOn: r.getBool('keepScreenOn') ?? true,
      libraryMinDurationSeconds: r.getInt('libraryMinDurationSeconds') ?? 0,
      libraryMinFileSizeMb: r.getDouble('libraryMinFileSizeMb') ?? 0,
      scanFormats: _mergeScanFormats(r.getStringList('scanFormats')),
      watchLinkageEnabled: r.getBool('watchLinkageEnabled') ?? true,
      onlineQuality: r.getString('onlineQuality') ?? '320k',
      showLyricsTranslation: r.getBool('showLyricsTranslation') ?? true,
      lyricFontSize: (r.getInt('lyricFontSize') ?? 1).clamp(0, 3),
      lyricOffsetMs: (r.getInt('lyricOffsetMs') ?? 0).clamp(-100, 100),
      onlineFailureBehavior:
          r.getString('onlineFailureBehavior') ?? 'autoswitch',
      streamCacheSizeMB: r.getInt('streamCacheSizeMB') ?? 200,
      autoResumeAfterInterruption:
          r.getBool('autoResumeAfterInterruption') ?? true,
      showRealQualitySizes: r.getBool('showRealQualitySizes') ?? false,
      language: r.getString('language') ?? 'system',
      hubEntryOrder:
          normalizeHubEntryOrder(r.getStringList('hubEntryOrder')),
    );
  }

  Future<void> _save(AppSettings next, {bool markChanged = true}) async {
    final prev = await _current();
    state = AsyncData(next);
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setDouble('volume', next.volume),
      prefs.setInt('playMode', next.playMode),
      prefs.setDouble('playbackSpeed', next.playbackSpeed),
      prefs.setBool('keepScreenOn', next.keepScreenOn),
      prefs.setInt('libraryMinDurationSeconds', next.libraryMinDurationSeconds),
      prefs.setDouble('libraryMinFileSizeMb', next.libraryMinFileSizeMb),
      prefs.setStringList('scanFormats', next.scanFormats),
      prefs.setBool('watchLinkageEnabled', next.watchLinkageEnabled),
      prefs.setString('onlineQuality', next.onlineQuality),
      prefs.setBool('showLyricsTranslation', next.showLyricsTranslation),
      prefs.setInt('lyricFontSize', next.lyricFontSize),
      prefs.setInt('lyricOffsetMs', next.lyricOffsetMs),
      prefs.setString('onlineFailureBehavior', next.onlineFailureBehavior),
      prefs.setInt('streamCacheSizeMB', next.streamCacheSizeMB),
      prefs.setBool('autoResumeAfterInterruption',
          next.autoResumeAfterInterruption),
      prefs.setBool('showRealQualitySizes', next.showRealQualitySizes),
      prefs.setString('language', next.language),
      prefs.setStringList('hubEntryOrder', next.hubEntryOrder),
    ]);
    // 统一后端镜像：同一条目集单事务写入 core settings_kv（键=Dart 字段名，
    // 与同步 payload 同键空间）。失败不阻断本端持久化
    await persistKvBackend(next);
    // 变更打点（公共层逐字段 / 平台层单节）：仅用户侧 setter 走这里；
    // 云端合并/恢复经 saveAll(markChanged: false)，不会误标成本地变更
    if (markChanged) {
      unawaited(markWatchSettingsChanged(prev, next));
    }
  }

  Future<void> setVolume(double v) async =>
      _save((await _current()).copyWith(volume: v));
  Future<void> setPlayMode(int m) async =>
      _save((await _current()).copyWith(playMode: m));
  Future<void> setPlaybackSpeed(double s) async =>
      _save((await _current()).copyWith(playbackSpeed: s));
  Future<void> setKeepScreenOn(bool v) async =>
      _save((await _current()).copyWith(keepScreenOn: v));
  Future<void> setLibraryMinDurationSeconds(int s) async =>
      _save((await _current()).copyWith(libraryMinDurationSeconds: s));
  Future<void> setLibraryMinFileSizeMb(double mb) async =>
      _save((await _current()).copyWith(libraryMinFileSizeMb: mb));
  Future<void> setScanFormats(List<String> v) async =>
      _save((await _current()).copyWith(scanFormats: v));
  Future<void> setWatchLinkageEnabled(bool v) async =>
      _save((await _current()).copyWith(watchLinkageEnabled: v));
  Future<void> setOnlineQuality(String v) async =>
      _save((await _current()).copyWith(onlineQuality: v));
  Future<void> setShowLyricsTranslation(bool v) async =>
      _save((await _current()).copyWith(showLyricsTranslation: v));
  Future<void> setLyricFontSize(int v) async =>
      _save((await _current()).copyWith(lyricFontSize: v.clamp(0, 3)));
  Future<void> setLyricOffsetMs(int v) async =>
      _save((await _current()).copyWith(lyricOffsetMs: v.clamp(-100, 100)));
  Future<void> setOnlineFailureBehavior(String v) async =>
      _save((await _current()).copyWith(onlineFailureBehavior: v));
  Future<void> setStreamCacheSizeMB(int v) async =>
      _save((await _current()).copyWith(streamCacheSizeMB: v.clamp(0, 2000)));

  Future<void> setAutoResumeAfterInterruption(bool v) async =>
      _save((await _current()).copyWith(autoResumeAfterInterruption: v));

  Future<void> setShowRealQualitySizes(bool v) async =>
      _save((await _current()).copyWith(showRealQualitySizes: v));

  Future<void> setLanguage(String v) async =>
      _save((await _current()).copyWith(language: v));

  Future<void> setHubEntryOrder(List<String> v) async =>
      _save((await _current()).copyWith(hubEntryOrder: v));

  /// 直接提交（状态 + 落盘），供云端设置合并/恢复使用：不打变更时间戳，
  /// 账本由同步流程显式写入
  Future<void> saveAll(AppSettings next) => _save(next, markChanged: false);
}

final settingsProvider = AsyncNotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);
