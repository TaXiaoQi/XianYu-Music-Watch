import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../core/json_parse.dart';
import 'plugin_models.dart';

/// 插件脚本与元数据本地存储。
class PluginStore {
  static const _sourcesKey = 'xianyu_plugin_sources_v4';

  final String dataDir;

  PluginStore(this.dataDir);

  String get _pluginsDir => p.join(dataDir, 'plugins');

  Future<List<PluginSource>> loadSources() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_sourcesKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = decodeJsonList(raw);
      return list.map((e) => PluginSource.fromJson(asJsonMap(e))).toList();
    } catch (e) {
      AppLog.warn('plugin', '读取插件列表失败: $e');
      return const [];
    }
  }

  Future<void> saveSources(List<PluginSource> sources) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _sourcesKey,
      jsonEncode(sources.map((e) => e.toJson()).toList()),
    );
  }

  Future<String> saveScript(String pluginId, String script) async {
    final dir = Directory(_pluginsDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    final path = p.join(_pluginsDir, '$pluginId.js');
    await File(path).writeAsString(script, flush: true);
    return path;
  }

  Future<String?> readScript(String pluginId) async {
    final path = p.join(_pluginsDir, '$pluginId.js');
    final file = File(path);
    if (!await file.exists()) return null;
    try {
      return await file.readAsString();
    } catch (e) {
      AppLog.warn('plugin', '读取插件脚本失败: $e');
      return null;
    }
  }

  Future<void> deleteScript(String pluginId) async {
    final path = p.join(_pluginsDir, '$pluginId.js');
    final file = File(path);
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (e) {
        AppLog.debug('plugin', '删除插件脚本失败: $e');
      }
    }
  }

  Future<void> clearAll() async {
    final dir = Directory(_pluginsDir);
    if (await dir.exists()) {
      try {
        await dir.delete(recursive: true);
      } catch (e) {
        AppLog.debug('plugin', '清空插件目录失败: $e');
      }
    }
    await saveSources(const []);
  }
}
