import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/json_parse.dart';
import '../core/settings.dart';
import 'settings_section_map.generated.dart'
    show kCoreCommonSettingKeys, coreSectionAffected;

// ==================== 设置同步三层模型 ====================
//
//   1) 公共层 settings_common.json：三端共有的设置，canonical 键统一调度，
//      逐字段 LWW（账本键 = canonical 字段名）；任一端改动，其他端跟随。
//   2) 平台层 settings_<platform>.json：端特有设置（桌面均衡器/主题布局、
//      移动端玻璃质感/桌面歌词、腕上端功能页顺序等），端内多设备同步。
//   3) 设备本地：不参与同步（下载路径、字体文件、USB 设备绑定等）。
//
// 平台内部再按 OS 差异拆分（桌面 win/mac/lin、移动 android/ios/ohos）时，
// 在平台层载荷里用 osWin/osMac/osLin 命名空间分节即可，公共层协议不变。

/// 公共 canonical 字段（v1）：改为消费 Core 生成的单点表
/// （settings_section_map.generated.dart，fixture 锁
/// test/fixtures/core/settings_section_map.json），原手工副本移除，
/// 调用点（kCommonSettingKeys）不变。
/// 单位与取值域规范：
///   - lyricOffsetMs 一律毫秒（桌面端 lyricsSyncOffset 为秒，接入时 ×1000）
///   - lyricFontSize 档位 0-3
///   - onlineQuality：'128k' | '320k' | 'flac' | 'hires' …（各端枚举对齐后接入）
///   - onlineFailureBehavior 各端枚举值不一致（watch 'autoswitch' vs 桌面 'stop'），
///     暂不进公共层，留平台层
const List<String> kCommonSettingKeys = kCoreCommonSettingKeys;

bool isCommonSettingKey(String key) => kCommonSettingKeys.contains(key);

/// 设置键 → 受影响分节（Core section_affected 单点，供账本写入路由）。
List<String> watchSectionAffected(String key) => coreSectionAffected(key);

bool? _bOf(Object? v) => v is bool ? v : null;
int? _iOf(Object? v) => v is num ? v.toInt() : null;
double? _dOf(Object? v) => v is num ? v.toDouble() : null;

// ─── 腕上端：公共层编解码 ───

/// 腕上端可同步字段 → 公共载荷（键名 canonical）
Map<String, dynamic> watchCommonToSyncMap(AppSettings s) => {
  'volume': s.volume,
  'playMode': s.playMode,
  'keepScreenOn': s.keepScreenOn,
  'onlineQuality': s.onlineQuality,
  'libraryMinDurationSeconds': s.libraryMinDurationSeconds,
  'libraryMinFileSizeMb': s.libraryMinFileSizeMb,
  'showLyricsTranslation': s.showLyricsTranslation,
  'lyricFontSize': s.lyricFontSize,
  'lyricOffsetMs': s.lyricOffsetMs,
  'streamCacheSizeMB': s.streamCacheSizeMB,
  'autoResumeAfterInterruption': s.autoResumeAfterInterruption,
  'showRealQualitySizes': s.showRealQualitySizes,
};

/// 平台层载荷（腕上端特有：功能页顺序）
Map<String, dynamic> watchPlatformToSyncMap(AppSettings s) => {
  'hubEntryOrder': s.hubEntryOrder,
};

/// 公共字段（云端载荷 → 本地设置）；缺失/非法字段回落本地值，数值按
/// 加载器同款 clamp 收紧
AppSettings applyWatchCommonSettings(
  AppSettings local,
  Map<String, dynamic> cloud,
) {
  return local.copyWith(
    volume: _dOf(cloud['volume']) ?? local.volume,
    playMode: _iOf(cloud['playMode']) ?? local.playMode,
    keepScreenOn: _bOf(cloud['keepScreenOn']) ?? local.keepScreenOn,
    onlineQuality: cloud['onlineQuality'] is String
        ? jsonString(cloud['onlineQuality'])
        : local.onlineQuality,
    libraryMinDurationSeconds:
        _iOf(cloud['libraryMinDurationSeconds']) ??
        local.libraryMinDurationSeconds,
    libraryMinFileSizeMb:
        _dOf(cloud['libraryMinFileSizeMb']) ?? local.libraryMinFileSizeMb,
    showLyricsTranslation:
        _bOf(cloud['showLyricsTranslation']) ?? local.showLyricsTranslation,
    lyricFontSize:
        _iOf(cloud['lyricFontSize'])?.clamp(0, 3) ?? local.lyricFontSize,
    lyricOffsetMs:
        _iOf(cloud['lyricOffsetMs'])?.clamp(-100, 100) ?? local.lyricOffsetMs,
    streamCacheSizeMB:
        _iOf(cloud['streamCacheSizeMB'])?.clamp(0, 2000) ??
        local.streamCacheSizeMB,
    autoResumeAfterInterruption:
        _bOf(cloud['autoResumeAfterInterruption']) ??
        local.autoResumeAfterInterruption,
    showRealQualitySizes:
        _bOf(cloud['showRealQualitySizes']) ?? local.showRealQualitySizes,
  );
}

/// 平台层（云端载荷 → 本地设置）
AppSettings applyWatchPlatformSettings(
  AppSettings local,
  Map<String, dynamic> cloud,
) {
  final order = cloud['hubEntryOrder'];
  return local.copyWith(
    hubEntryOrder: order is List
        ? normalizeHubEntryOrder(order.map((e) => e.toString()).toList())
        : local.hubEntryOrder,
  );
}

/// 对比两次快照，返回实际变更的公共字段（供本地变更打点）
List<String> watchCommonChangedKeys(AppSettings prev, AppSettings next) {
  final a = watchCommonToSyncMap(prev);
  final b = watchCommonToSyncMap(next);
  bool sameValue(Object? x, Object? y) =>
      x is List && y is List ? jsonEncode(x) == jsonEncode(y) : x == y;
  return [
    for (final e in a.entries)
      if (!sameValue(b[e.key], e.value)) e.key,
  ];
}

/// 本地设置变更打点：公共字段逐个记时刻，平台字段（hubEntryOrder）记单节
/// 时刻。供 SettingsNotifier._save 在每次用户侧提交后调用；云端合并/恢复
/// 走 saveAll，不经过这里，避免把云端值误标成本地变更。
Future<void> markWatchSettingsChanged(
  AppSettings prev,
  AppSettings next,
) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  final changed = watchCommonChangedKeys(prev, next);
  if (changed.isNotEmpty) {
    final table = Map<String, int>.from(await readWatchCommonTs());
    for (final k in changed) {
      table[k] = now;
    }
    await writeWatchCommonTs(table);
  }
  final orderChanged =
      jsonEncode(prev.hubEntryOrder) != jsonEncode(next.hubEntryOrder);
  if (orderChanged) {
    await writeWatchPlatformTs(now);
  }
}

// ─── 时间戳账本（公共层逐字段；平台层单分节） ───

/// 公共层账本：canonical 字段 → 最近一次本端变更/采纳时刻
Map<String, int> sanitizeTsMap(Object? candidate) {
  if (candidate is! Map) return const {};
  final table = <String, int>{};
  candidate.forEach((key, value) {
    if (key is String && key.isNotEmpty && value is num && value > 0) {
      table[key] = value.toInt();
    }
  });
  return table;
}

Future<Map<String, int>> readWatchCommonTs() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString('watch_common_ts_v1');
  if (raw == null || raw.isEmpty) return <String, int>{};
  try {
    return sanitizeTsMap(jsonDecode(raw));
  } catch (_) {
    // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
    return <String, int>{};
  }
}

Future<void> writeWatchCommonTs(Map<String, int> table) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('watch_common_ts_v1', jsonEncode(table));
}

Future<int> readWatchPlatformTs() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getInt('watch_platform_ts_v1') ?? 0;
}

Future<void> writeWatchPlatformTs(int ts) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setInt('watch_platform_ts_v1', ts);
}
