import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../sync/settings_sync.dart';
import 'settings_backend.dart';

/// 本地曲库扫描支持的音频格式（与桌面/移动端保持一致）。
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

/// 功能页入口 id → 展示文案（与 local_music_hub 的入口一一对应，单一来源）
const Map<String, String> kHubEntryLabels = {
  'account': '账号',
  'daily': '每日推荐',
  'toplist': '音源榜单',
  'favorites': '收藏',
  'playlists': '歌单',
  'local': '本地音乐',
  'search': '搜索',
  'settings': '设置',
};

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

/// 腕上端持久化设置模型。
///
/// 所有字段均带默认值，可在未加载持久化数据时作为安全兜底；字段通过
/// [copyWith] 做不可变更新，由 [SettingsNotifier] 串行落盘并镜像到 Rust
/// 统一设置后端、云同步与备份。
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

  /// 返回替换部分字段后的新设置对象（其余字段保持当前值）。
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
      libraryMinFileSizeMb: libraryMinFileSizeMb ?? this.libraryMinFileSizeMb,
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
      showRealQualitySizes: showRealQualitySizes ?? this.showRealQualitySizes,
      language: language ?? this.language,
      hubEntryOrder: hubEntryOrder ?? this.hubEntryOrder,
    );
  }
}

/// 设置状态管理：启动时从统一后端或本端 SharedPreferences 读取，所有
/// 写入经串行队列落盘并同步到 Rust 后端，避免并发写丢失更新。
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
      hubEntryOrder: normalizeHubEntryOrder(r.getStringList('hubEntryOrder')),
    );
  }

  /// 写队列：所有设置变更串行执行「读当前值 → 计算新值 → 落盘」，
  /// 避免并发 setter 在 await 间隙互相覆盖（丢更新）。
  Future<void> _writeQueue = Future<void>.value();

  /// 串行化一次读改写。[markChanged] 为 false 时不打本地变更时间戳
  /// （云端合并/恢复经 saveAll 走这条路径）。
  Future<void> _update(
    AppSettings Function(AppSettings current) mutate, {
    bool markChanged = true,
  }) {
    final run = _writeQueue.then((_) async {
      final prev = await _current();
      final next = mutate(prev);
      await _save(prev, next, markChanged: markChanged);
    });
    // 队列自身吞掉异常继续向后走，调用方仍能收到本次写入的错误
    _writeQueue = run.catchError((_) {});
    return run;
  }

  Future<void> _save(
    AppSettings prev,
    AppSettings next, {
    bool markChanged = true,
  }) async {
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
      prefs.setBool(
        'autoResumeAfterInterruption',
        next.autoResumeAfterInterruption,
      ),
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

  /// 以下 setter 均为用户级变更入口：串行落盘并标记本地变更时间戳。
  Future<void> setVolume(double v) =>
      _update((s) => s.copyWith(volume: v.clamp(0.0, 1.0)));
  Future<void> setPlayMode(int m) =>
      _update((s) => s.copyWith(playMode: m.clamp(0, 2)));
  Future<void> setPlaybackSpeed(double v) =>
      _update((cur) => cur.copyWith(playbackSpeed: v));
  Future<void> setKeepScreenOn(bool v) =>
      _update((s) => s.copyWith(keepScreenOn: v));
  Future<void> setLibraryMinDurationSeconds(int v) =>
      _update((cur) => cur.copyWith(libraryMinDurationSeconds: v));
  Future<void> setLibraryMinFileSizeMb(double mb) =>
      _update((s) => s.copyWith(libraryMinFileSizeMb: mb));
  Future<void> setScanFormats(List<String> v) =>
      _update((s) => s.copyWith(scanFormats: v));
  Future<void> setWatchLinkageEnabled(bool v) =>
      _update((s) => s.copyWith(watchLinkageEnabled: v));
  Future<void> setOnlineQuality(String v) =>
      _update((s) => s.copyWith(onlineQuality: v));
  Future<void> setShowLyricsTranslation(bool v) =>
      _update((s) => s.copyWith(showLyricsTranslation: v));
  Future<void> setLyricFontSize(int v) =>
      _update((s) => s.copyWith(lyricFontSize: v.clamp(0, 3)));
  Future<void> setLyricOffsetMs(int v) =>
      _update((s) => s.copyWith(lyricOffsetMs: v.clamp(-100, 100)));
  Future<void> setOnlineFailureBehavior(String v) =>
      _update((s) => s.copyWith(onlineFailureBehavior: v));
  Future<void> setStreamCacheSizeMB(int v) =>
      _update((s) => s.copyWith(streamCacheSizeMB: v.clamp(0, 2000)));

  Future<void> setAutoResumeAfterInterruption(bool v) =>
      _update((s) => s.copyWith(autoResumeAfterInterruption: v));

  Future<void> setShowRealQualitySizes(bool v) =>
      _update((s) => s.copyWith(showRealQualitySizes: v));

  Future<void> setLanguage(String v) => _update((s) => s.copyWith(language: v));

  Future<void> setHubEntryOrder(List<String> v) =>
      _update((s) => s.copyWith(hubEntryOrder: v));

  /// 直接提交（状态 + 落盘），供云端设置合并/恢复使用：不打变更时间戳，
  /// 账本由同步流程显式写入
  Future<void> saveAll(AppSettings next) =>
      _update((_) => next, markChanged: false);
}

final settingsProvider = AsyncNotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);
