import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:xianyu_client_shared/plugin_update_core.dart';

import '../core/application_logger.dart';
import '../core/json_parse.dart';
import '../rust/api.dart' as frb;
import 'plugin_engine.dart';
import 'plugin_models.dart';
import 'plugin_preferences.dart';
import 'plugin_provider.dart';
import 'plugin_subscriptions.dart';
import 'plugin_update_tombstones.dart';

export 'package:xianyu_client_shared/plugin_update_core.dart'
    show PluginUpdateCheckResult;

/// 版本号比较：Rust（Core version 单点，对齐 TS compareVersions）优先，
/// 失败回退共享 Dart 实现（语义对齐 Core：prerelease < stable、数值>字符串、
/// 缺段补数值 0、数字/字母边界拆分）。
int compareVersions(String a, String b) {
  try {
    return frb.compareVersions(a: a, b: b);
  } catch (_) {
    // 兜底：native 库未加载，走共享 Dart 实现
    return comparePluginVersionsFallback(a, b);
  }
}

String? _extractMusicFreeVersion(String script) =>
    extractMusicFreeVersionFallback(script);

String? _extractMusicFreeSrcUrl(String script) =>
    extractMusicFreeSrcUrlFallback(script);

/// 插件更新检查与执行服务。
class PluginUpdateService {
  final PluginEngine engine;
  final PluginManager manager;

  final List<PluginSubscription> Function()? subscriptionsReader;

  /// 统一 /api action 调用通道（复用登录态请求 client）；
  /// 为 null 时全部走本地逻辑。
  final Future<Map<String, dynamic>> Function(
    String action,
    Map<String, dynamic> body,
  )?
  serverAction;

  PluginUpdateService(
    this.engine,
    this.manager, {
    this.subscriptionsReader,
    this.serverAction,
  });

  late final PluginSubscriptionResolver _subscriptionResolver =
      PluginSubscriptionResolver(
        fetchScript: fetchPluginScript,
        serverResolve: _resolveSubscriptionServer,
      );

  Future<PluginSubscriptionResolution?> _resolveSubscriptionServer(
    String subUrl,
  ) async {
    final invoker = serverAction;
    if (invoker == null) return null;
    try {
      final data = await invoker('plugin_subscription_resolve', {
        'url': subUrl,
      });
      final rawItems = data['items'];
      if (rawItems is List) {
        final items = <PluginSubscriptionItem>[];
        for (final it in rawItems) {
          if (it is! Map) continue;
          final u = jsonStringOrNull(it['url'])?.trim() ?? '';
          if (u.isEmpty) continue;
          items.add((
            url: u,
            version: it['version'] is String
                ? jsonString(it['version']).trim()
                : null,
            name: it['name'] is String ? jsonString(it['name']) : null,
          ));
        }
        if (items.isNotEmpty) {
          return (items: items, isBakav2: data['isBakav2'] == true);
        }
      }
    } catch (e) {
      AppLog.debug('plugin', '服务端订阅解析失败($subUrl): $e');
    }
    return null;
  }

  Future<PluginUpdateCheckResult?> checkPluginUpdate(
    PluginSource source,
  ) async {
    if (await PluginPreferences.getSkipUpdateCheck(source.id)) {
      return null;
    }
    final subPlugin = await _subscriptionResolver.findPlugin(
      subscriptions: subscriptionsReader?.call() ?? const [],
      filePath: source.sourceUrl,
      pluginName: source.name,
    );
    return resolveLocalPluginUpdateCandidate(
      source: source,
      readScript: engine.store.readScript,
      fetchScript: fetchPluginScript,
      compareVersions: (a, b) async => compareVersions(a, b),
      isBakaV2PluginScript: engine.isBakaV2PluginScript,
      parseLxScriptInfo: engine.parseLxScriptInfo,
      extractVersion: _extractMusicFreeVersion,
      extractSrcUrl: _extractMusicFreeSrcUrl,
      contentHash: (script) => sha256.convert(utf8.encode(script)).toString(),
      subscriptionVersion: subPlugin?.version,
      subscriptionUpdateUrl: subPlugin?.url,
      subscriptionIsBakav2: subPlugin?.subscriptionIsBakav2 ?? false,
    );
  }

  Future<({bool success, PluginSource? newSource, String message})>
  performPluginUpdate(
    PluginSource source,
    PluginUpdateCheckResult checkResult,
  ) async {
    final newScript = checkResult.newScript;
    if (newScript == null) {
      return (success: false, newSource: null, message: '无新脚本可更新');
    }
    try {
      final newSource = await manager.installFromScript(
        newScript,
        fileName: checkResult.updateUrl,
        sourceUrl: checkResult.updateUrl,
      );
      if (newSource.id != source.id) {
        // 更新换 id 后保持原插件在列表中的排序位置（用户反馈：更新即沉底）。
        final oldSources = manager.sources;
        final oldIndex = oldSources.indexWhere((s) => s.id == source.id);
        final oldOrder = oldIndex >= 0
            ? (oldSources[oldIndex].sortOrder ?? oldIndex)
            : null;
        await manager.remove(source.id);
        if (oldOrder != null) {
          await manager.inheritSortOrder(newSource.id, oldOrder);
        }
        // 更新即换 id：落墓碑让下载跳过恢复，并顺手清理云端残留。
        await PluginUpdateTombstones.add([source.id]);
      }
      return (
        success: true,
        newSource: newSource,
        message: '${source.name} 已更新到 ${newSource.version}',
      );
    } catch (e) {
      final msg = e is PluginEngineException ? e.message : e.toString();
      return (success: false, newSource: null, message: '更新失败: $msg');
    }
  }

  Future<Map<String, PluginUpdateCheckResult>> checkAll() async {
    final results = <String, PluginUpdateCheckResult>{};

    // 服务端批量 plugin_update_check 优先（≤50 个）；
    // 命中 hasUpdate 的直接取脚本，未命中/失败/未配置逐条回退本地检查。
    final serverResults = await _serverBatchUpdateCheck();
    final pendingFallback = <PluginSource>[];
    for (final source in manager.sources) {
      final hit = serverResults?[source.id];
      if (hit != null && hit.hasUpdate) {
        try {
          final newScript = await fetchPluginScript(hit.updateUrl);
          if (newScript != null && newScript.isNotEmpty) {
            results[source.id] = PluginUpdateCheckResult(
              hasUpdate: true,
              currentVersion: source.version,
              newVersion: hit.newVersion,
              newScript: newScript,
              updateUrl: hit.updateUrl,
            );
            continue;
          }
        } catch (e) {
          AppLog.warn('plugin', '[update] ${source.name} 服务端更新脚本拉取失败: $e');
        }
      }
      pendingFallback.add(source);
    }

    for (final source in pendingFallback) {
      try {
        final result = await checkPluginUpdate(source);
        if (result != null) results[source.id] = result;
      } catch (e) {
        AppLog.warn('plugin', '[update] ${source.name} 检查更新失败: $e');
      }
    }
    return results;
  }

  static const int _serverBatchLimit = 50;

  Future<Map<String, ({bool hasUpdate, String newVersion, String updateUrl})>?>
  _serverBatchUpdateCheck() async {
    final invoker = serverAction;
    if (invoker == null) return null;
    try {
      await PluginEngine.ensureFormatRules();
      final subs = subscriptionsReader?.call() ?? const [];
      final plugins = <Map<String, dynamic>>[];
      final idToSource = <String, PluginSource>{};
      for (final source in manager.sources.take(_serverBatchLimit)) {
        if (await PluginPreferences.getSkipUpdateCheck(source.id)) continue;
        final entry = <String, dynamic>{
          'id': source.id,
          'name': source.name,
          'version': source.version,
          'format': source.format.value,
          'srcUrl': source.sourceUrl.startsWith('http') ? source.sourceUrl : '',
        };
        // 订阅归属本地无法廉价确定；仅一个订阅时直接下发
        if (subs.length == 1 && subs.first.url.isNotEmpty) {
          entry['subscriptionUrl'] = subs.first.url;
        }
        plugins.add(entry);
        idToSource[source.id] = source;
      }
      if (plugins.isEmpty) return {};
      final data = await invoker('plugin_update_check', {'plugins': plugins});
      final raw = data['results'];
      if (raw is! List) return null;
      final out =
          <String, ({bool hasUpdate, String newVersion, String updateUrl})>{};
      for (final r in raw) {
        if (r is! Map) continue;
        final id = (r['id'] ?? '').toString();
        if (!idToSource.containsKey(id)) continue;
        out[id] = (
          hasUpdate: r['hasUpdate'] == true,
          newVersion: (r['newVersion'] ?? '').toString(),
          updateUrl: (r['updateUrl'] ?? '').toString(),
        );
      }
      return out;
    } catch (_) {
      // 服务端不可用：整体回退本地检查
      return null;
    }
  }
}
