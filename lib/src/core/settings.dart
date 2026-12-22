import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_settings.dart';
import 'settings_backend.dart';

export 'app_settings.dart';

List<String> _mergeScanFormats(List<String>? saved) {
  if (saved == null) return kSupportedScanFormats;
  return saved;
}

/// 功能页入口 id → 展示文案（与 app/standalone_shell.dart 的入口一一对应，
/// 单一来源）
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

/// 设置变更钩子（由 sync 层注册）：用户侧 setter 落盘后通知同步账本打点。
/// core 不反向依赖 sync；未注册时（单元测试/纯本地）仅静默跳过打点。
typedef SettingsChangedListener =
    Future<void> Function(AppSettings prev, AppSettings next);

SettingsChangedListener? settingsChangedListener;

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
    // 云端合并/恢复经 saveAll(markChanged: false)，不会误标成本地变更。
    // sync 层通过 settingsChangedListener 注入打点实现，core 不直接依赖 sync。
    if (markChanged) {
      final listener = settingsChangedListener;
      if (listener != null) unawaited(listener(prev, next));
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
