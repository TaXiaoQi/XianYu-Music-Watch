import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../core/json_parse.dart';

/// 插件订阅源配置。
class PluginSubscription {
  final String id;
  final String name;
  final String url;
  final int addedAt;

  const PluginSubscription({
    required this.id,
    required this.name,
    required this.url,
    required this.addedAt,
  });

  factory PluginSubscription.fromJson(Map<String, dynamic> j) =>
      PluginSubscription(
        id: jsonStringOrNull(j['id']) ?? '',
        name: jsonStringOrNull(j['name']) ?? '',
        url: jsonStringOrNull(j['url']) ?? '',
        addedAt: jsonNumOrNull(j['addedAt'])?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'addedAt': addedAt,
  };
}

/// 插件订阅列表控制器。
class PluginSubscriptionsNotifier
    extends StateNotifier<List<PluginSubscription>> {
  PluginSubscriptionsNotifier() : super(const []) {
    unawaited(_load());
  }

  static const _key = 'xianyu_plugin_subscriptions';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return;
      final list = decodeJsonList(raw);
      final loaded = list
          .whereType<Map>()
          .map((e) => PluginSubscription.fromJson(e.cast<String, dynamic>()))
          .where((s) => s.url.isNotEmpty)
          .toList();
      if (state.isNotEmpty) return;
      state = loaded;
    } catch (e) {
      AppLog.warn('plugin', '读取插件订阅失败: $e');
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode(state.map((e) => e.toJson()).toList()),
      );
    } catch (e) {
      AppLog.warn('plugin', '保存插件订阅失败: $e');
    }
  }

  String _fallbackName(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final lastSeg = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
    return '${uri.host}${lastSeg.isNotEmpty ? '/$lastSeg' : ''}';
  }

  Future<void> addFromInstall(String url, {String? name}) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    if (state.any((s) => s.url == trimmed)) return;
    state = [
      ...state,
      PluginSubscription(
        id: 'sub_${DateTime.now().millisecondsSinceEpoch}',
        name: (name != null && name.trim().isNotEmpty)
            ? name.trim()
            : _fallbackName(trimmed),
        url: trimmed,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    ];
    await _persist();
  }

  Future<void> remove(String id) async {
    state = state.where((s) => s.id != id).toList();
    await _persist();
  }

  /// 按订阅链接批量移除（云端删除广播裁剪），无匹配时静默返回。
  Future<void> removeByUrls(Iterable<String> urls) async {
    final rm = urls.toSet();
    if (rm.isEmpty) return;
    final next = state.where((s) => !rm.contains(s.url)).toList();
    if (next.length == state.length) return;
    state = next;
    await _persist();
  }

  Future<int> mergeFromCloud(List<Map<String, dynamic>> cloud) async {
    final knownUrls = state.map((s) => s.url).toSet();
    var added = 0;
    for (final raw in cloud) {
      final url = jsonStringOrNull(raw['url'])?.trim() ?? '';
      if (url.isEmpty || knownUrls.contains(url)) continue;
      state = [
        ...state,
        PluginSubscription(
          id: jsonStringOrNull(raw['id'])?.isNotEmpty == true
              ? jsonString(raw['id'])
              : 'sub_${DateTime.now().millisecondsSinceEpoch}_$added',
          name: (jsonStringOrNull(raw['name'])?.trim().isNotEmpty ?? false)
              ? jsonString(raw['name'])
              : _fallbackName(url),
          url: url,
          addedAt:
              jsonNumOrNull(raw['addedAt'])?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
        ),
      ];
      knownUrls.add(url);
      added++;
    }
    if (added > 0) await _persist();
    return added;
  }
}

final pluginSubscriptionsProvider =
    StateNotifierProvider<
      PluginSubscriptionsNotifier,
      List<PluginSubscription>
    >((ref) => PluginSubscriptionsNotifier());
