import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../rust/api.dart' as frb;
import 'application_logger.dart';
import 'settings.dart';

// ===========================================================================
// 设置统一后端（xianyu_core settings_store）：与移动端/桌面端同构的 kv 存储。
// - 键 = Dart 字段名（与设置同步 payload 同键空间，一源三用）
// - 值 = jsonEncode(prefs 原始值)
// - SQLite settings_kv 表，与曲库共用 library.db；批量 upsert 单事务
// 过渡期双写：SharedPreferences 仍是加载事实源（兼容回滚），core kv 为
// 权威镜像；首启/老用户首次进入本版则把 prefs 全量迁移进 core。
// ===========================================================================

/// 设置库路径（与 dbPathProvider 同库，但不依赖 riverpod）
Future<String> _settingsDbPath() async {
  final base = await getApplicationSupportDirectory();
  final dir = p.join(base.path, 'xianyu');
  final d = Directory(dir);
  if (!d.existsSync()) d.createSync(recursive: true);
  return p.join(dir, 'library.db');
}

/// 当前设置 → 统一后端 kv 条目（键与 _save 的 prefs.setX 清单一一对应）
String _settingsKvEntriesJson(AppSettings next) => jsonEncode({
      'volume': jsonEncode(next.volume),
      'playMode': jsonEncode(next.playMode),
      'playbackSpeed': jsonEncode(next.playbackSpeed),
      'keepScreenOn': jsonEncode(next.keepScreenOn),
      'libraryMinDurationSeconds': jsonEncode(next.libraryMinDurationSeconds),
      'libraryMinFileSizeMb': jsonEncode(next.libraryMinFileSizeMb),
      'scanFormats': jsonEncode(next.scanFormats),
      'watchLinkageEnabled': jsonEncode(next.watchLinkageEnabled),
      'onlineQuality': jsonEncode(next.onlineQuality),
      'showLyricsTranslation': jsonEncode(next.showLyricsTranslation),
      'lyricFontSize': jsonEncode(next.lyricFontSize),
      'lyricOffsetMs': jsonEncode(next.lyricOffsetMs),
      'onlineFailureBehavior': jsonEncode(next.onlineFailureBehavior),
      'streamCacheSizeMB': jsonEncode(next.streamCacheSizeMB),
      'autoResumeAfterInterruption': jsonEncode(next.autoResumeAfterInterruption),
      'showRealQualitySizes': jsonEncode(next.showRealQualitySizes),
      'language': jsonEncode(next.language),
      'hubEntryOrder': jsonEncode(next.hubEntryOrder),
    });

/// 写入统一后端（失败不阻断主流程：core 未就绪/迁移期异常仅告警）
Future<void> persistKvBackend(AppSettings next) async {
  try {
    final dbPath = await _settingsDbPath();
    await frb.settingsKvSet(
      dbPath: dbPath,
      entriesJson: _settingsKvEntriesJson(next),
    );
  } catch (e) {
    AppLog.warn('settings', '统一后端 kv 写入失败（不影响本端持久化）: $e');
  }
}

/// 读取统一后端全量 kv；未初始化/无数据返回 null（走本端 prefs 路径）
Future<Map<String, dynamic>?> loadKvBackend() async {
  try {
    final dbPath = await _settingsDbPath();
    final raw = await frb.settingsKvGetAll(dbPath: dbPath);
    if (raw.isEmpty) return null;
    final doc = jsonDecode(raw);
    if (doc is! Map || doc.isEmpty) return null;
    return Map<String, dynamic>.from(doc);
  } catch (e) {
    AppLog.warn('settings', '统一后端 kv 读取失败（回退本端 prefs）: $e');
    return null;
  }
}

/// 首次接入：把本端 SharedPreferences 全量迁移进统一后端（幂等，
/// 之后由 persist 双写保持新鲜）
Future<void> migratePrefsIntoKvBackend(SharedPreferences prefs) async {
  try {
    final entries = <String, dynamic>{};
    for (final key in prefs.getKeys()) {
      final v = prefs.get(key);
      if (v == null) continue;
      entries[key] = jsonEncode(v);
    }
    if (entries.isEmpty) return;
    final dbPath = await _settingsDbPath();
    await frb.settingsKvSet(dbPath: dbPath, entriesJson: jsonEncode(entries));
  } catch (e) {
    AppLog.warn('settings', 'prefs → 统一后端迁移失败（下次启动重试）: $e');
  }
}

/// 加载侧读取抽象：core kv 与本端 prefs 同一接口
abstract class SettingsPrefsReader {
  bool? getBool(String key);
  int? getInt(String key);
  double? getDouble(String key);
  String? getString(String key);
  List<String>? getStringList(String key);
}

/// 统一后端 kv → prefs 读取语义的适配视图
class KvPrefsReader implements SettingsPrefsReader {
  KvPrefsReader(this._map);
  final Map<String, dynamic> _map;

  Object? _raw(String key) {
    final v = _map[key];
    if (v is! String) return v;
    try {
      return jsonDecode(v);
    } catch (_) {
      return v;
    }
  }

  @override
  bool? getBool(String key) {
    final v = _raw(key);
    return v is bool ? v : (v is num ? v != 0 : null);
  }

  @override
  int? getInt(String key) {
    final v = _raw(key);
    return v is int ? v : (v is num ? v.toInt() : null);
  }

  @override
  double? getDouble(String key) {
    final v = _raw(key);
    return v is double ? v : (v is num ? v.toDouble() : null);
  }

  @override
  String? getString(String key) {
    final v = _raw(key);
    return v is String ? v : null;
  }

  @override
  List<String>? getStringList(String key) {
    final v = _raw(key);
    if (v is List) return v.map((e) => e.toString()).toList();
    return null;
  }
}

/// 本端 SharedPreferences 适配（迁移期/回退路径）
class PrefsReader implements SettingsPrefsReader {
  PrefsReader(this._prefs);
  final SharedPreferences _prefs;

  @override
  bool? getBool(String key) => _prefs.getBool(key);
  @override
  int? getInt(String key) => _prefs.getInt(key);
  @override
  double? getDouble(String key) => _prefs.getDouble(key);
  @override
  String? getString(String key) => _prefs.getString(key);
  @override
  List<String>? getStringList(String key) => _prefs.getStringList(key);
}
