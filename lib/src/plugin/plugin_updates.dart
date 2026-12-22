import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../core/application_logger.dart';
import '../core/json_parse.dart';
import '../rust/api.dart' as frb;
import '../sync/plugin_update_tombstones.dart';
import 'plugin_engine.dart';
import 'plugin_models.dart';
import 'plugin_preferences.dart';
import 'plugin_provider.dart';
import 'plugin_subscriptions.dart';

/// 插件更新检查结果。
class PluginUpdateCheckResult {
  final bool hasUpdate;
  final String currentVersion;
  final String newVersion;
  final String? newScript;
  final String updateUrl;

  PluginUpdateCheckResult({
    required this.hasUpdate,
    required this.currentVersion,
    required this.newVersion,
    this.newScript,
    required this.updateUrl,
  });
}

/// 版本号比较：Rust（Core version 单点，对齐 TS compareVersions）优先，
/// 失败回退本地实现（语义对齐 Core：prerelease < stable、数值>字符串、
/// 缺段补数值 0、数字/字母边界拆分）。
int compareVersions(String a, String b) {
  try {
    return frb.compareVersions(a: a, b: b);
  } catch (_) {
    // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
    return _compareVersionsLocal(a, b);
  }
}

/// 本地 fallback（与 Core version.rs 逐字对齐）。
int _compareVersionsLocal(String a, String b) {
  final pa = _parseVersionParts(a);
  final pb = _parseVersionParts(b);
  final maxLen = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < maxLen; i++) {
    final av = i < pa.length ? pa[i] : const _Token.num(0);
    final bv = i < pb.length ? pb[i] : const _Token.num(0);
    final diff = _compareToken(av, bv);
    if (diff != 0) return diff;
  }
  return 0;
}

class _Token {
  final int? num;
  final String? str;
  const _Token.num(this.num) : str = null;
  const _Token.str(this.str) : num = null;
}

/// 数值 vs 数值比大小；数值恒大于字符串；字符串按字典序。
int _compareToken(_Token a, _Token b) {
  final an = a.num, bn = b.num;
  if (an != null && bn != null) return an.compareTo(bn);
  if (an != null) return 1;
  if (bn != null) return -1;
  return (a.str ?? '').compareTo(b.str ?? '');
}

/// TS parseVersionParts：剥 v 前缀、数字/字母边界插点、按 `[.\-_+]+`
/// 分段、数字段转数值、其余段转小写字符串。
List<_Token> _parseVersionParts(String v) {
  var s = v.trim();
  // /^[vV]\s*/：只剥一次 v/V 及紧随空白。
  if (s.startsWith('v') || s.startsWith('V')) {
    s = s.substring(1).trimLeft();
  }
  // 数字/字母边界插 '.'。
  final spaced = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    spaced.write(c);
    if (i + 1 < s.length) {
      final n = s[i + 1];
      final boundary =
          (RegExp(r'\d').hasMatch(c) && RegExp(r'[a-zA-Z]').hasMatch(n)) ||
          (RegExp(r'[a-zA-Z]').hasMatch(c) && RegExp(r'\d').hasMatch(n));
      if (boundary) spaced.write('.');
    }
  }
  return spaced
      .toString()
      .split(RegExp(r'[.\-_+]'))
      .where((p) => p.isNotEmpty)
      .map(
        (p) => RegExp(r'^\d+$').hasMatch(p)
            ? _Token.num(int.tryParse(p) ?? 0)
            : _Token.str(p.toLowerCase()),
      )
      .toList();
}

String? _extractMusicFreeVersion(String script) {
  final propMatches = RegExp(
    r'[{,]\s*version\s*:\s*[\x27\x22]([^\x27\x22]+)[\x27\x22]',
  ).allMatches(script);
  if (propMatches.isNotEmpty) {
    return propMatches.last.group(1);
  }
  final match = RegExp(
    r'version\s*[=:]\s*[\x27\x22]([^\x27\x22]+)[\x27\x22]',
  ).firstMatch(script);
  return match?.group(1);
}

String? _extractMusicFreeSrcUrl(String script) {
  final propMatches = RegExp(
    r'[{,]\s*srcUrl\s*:\s*[\x27\x22]([^\x27\x22]+)[\x27\x22]',
  ).allMatches(script);
  if (propMatches.isNotEmpty) {
    return propMatches.last.group(1);
  }
  final match = RegExp(
    r'srcUrl\s*[=:]\s*[\x27\x22]([^\x27\x22]+)[\x27\x22]',
  ).firstMatch(script);
  return match?.group(1);
}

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

  final Map<
    String,
    ({int at, List<({String url, String? version, String? name})> items})
  >
  _subCache = {};
  final Map<
    String,
    Future<
      ({int at, List<({String url, String? version, String? name})> items})
    >
  >
  _subFetchInFlight = {};
  static const int _subCacheTtlMs = 5 * 60 * 1000;

  List<({String url, String? version, String? name})> _parseSubscriptionItems(
    String content,
    String? subUrl,
  ) {
    try {
      final json = jsonDecode(content);
      final list = json is List
          ? json
          : (json is Map
                ? (json['plugins'] ??
                      json['plugin'] ??
                      json['packages'] ??
                      json['items'] ??
                      json['providers'] ??
                      json['platforms'] ??
                      json['sources'])
                : null);
      if (list is! List) {
        return <({String url, String? version, String? name})>[];
      }
      // Baka V2 订阅清单（/bakav2?key=...）：包项可能无 url 只有平台参数，
      // 按 <订阅URL>&p=<平台> 拼出各平台包地址
      final isBakav2Url =
          subUrl != null && RegExp(r'/bakav2(\?|$)').hasMatch(subUrl.trim());
      String? joinP(String p) {
        if (subUrl == null) return null;
        final base = subUrl.trim();
        return '$base${base.contains('?') ? '&' : '?'}'
            'p=${Uri.encodeQueryComponent(p)}';
      }

      final out = <({String url, String? version, String? name})>[];
      for (final it in list) {
        if (it is! Map) continue;
        final url = jsonStringOrNull(it['url'])?.trim() ?? '';
        if (url.isNotEmpty) {
          out.add((
            url: url,
            version: it['version'] is String
                ? jsonString(it['version']).trim()
                : null,
            name: it['name'] is String ? jsonString(it['name']) : null,
          ));
          continue;
        }
        final p =
            (it['p'] ?? it['platform'] ?? it['platformKey'] ?? it['package'])
                .toString()
                .trim();
        if (!isBakav2Url || p.isEmpty) continue;
        final joined = joinP(p);
        if (joined == null) continue;
        out.add((
          url: joined,
          version: it['version'] is String
              ? jsonString(it['version']).trim()
              : null,
          name: it['name'] is String ? jsonString(it['name']) : null,
        ));
      }
      return out;
    } catch (_) {
      // 解析兜底：订阅清单格式异常按空列表处理
      return <({String url, String? version, String? name})>[];
    }
  }

  Future<List<({String url, String? version, String? name})>>
  _getSubscriptionItems(String subUrl) async {
    final cached = _subCache[subUrl];
    if (cached != null &&
        DateTime.now().millisecondsSinceEpoch - cached.at <= _subCacheTtlMs) {
      return cached.items;
    }
    Future<
      ({int at, List<({String url, String? version, String? name})> items})
    >?
    inFlight = _subFetchInFlight[subUrl];
    if (inFlight == null) {
      inFlight = (() async {
        // 服务端 plugin_subscription_resolve 优先（含 8 分钟服务端缓存），
        // 失败/未配置回退本地抓取 + bakav2 拼包
        final invoker = serverAction;
        if (invoker != null) {
          try {
            final data = await invoker('plugin_subscription_resolve', {
              'url': subUrl,
            });
            final rawItems = data['items'];
            if (rawItems is List) {
              final items = <({String url, String? version, String? name})>[];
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
                return (
                  at: DateTime.now().millisecondsSinceEpoch,
                  items: items,
                );
              }
            }
          } catch (_) {
            // 服务端不可用：回退本地抓取
          }
        }
        final content = await fetchPluginScript(subUrl);
        return (
          at: DateTime.now().millisecondsSinceEpoch,
          items: content == null
              ? <({String url, String? version, String? name})>[]
              : _parseSubscriptionItems(content, subUrl),
        );
      })();
      _subFetchInFlight[subUrl] = inFlight;
    }
    try {
      final entry = await inFlight;
      _subCache[subUrl] = entry;
      return entry.items;
    } finally {
      if (identical(_subFetchInFlight[subUrl], inFlight)) {
        unawaited(_subFetchInFlight.remove(subUrl));
      }
    }
  }

  String _stripUrlQuery(String u) {
    try {
      final uri = Uri.parse(u);
      return '${uri.scheme}://${uri.authority}${uri.path}';
    } catch (_) {
      // 解析兜底：URL 解析失败按原串返回
      return u;
    }
  }

  bool _matchSubscriptionItem(
    ({String url, String? version, String? name}) item,
    String filePath,
    String pluginName,
  ) {
    if (item.url == filePath) return true;
    final itemStrip = _stripUrlQuery(item.url);
    final fileStrip = _stripUrlQuery(filePath);
    if (itemStrip.isNotEmpty &&
        fileStrip.isNotEmpty &&
        itemStrip == fileStrip) {
      return true;
    }
    final itemName = item.name;
    if (pluginName.isNotEmpty &&
        itemName != null &&
        itemName.trim() == pluginName.trim()) {
      return true;
    }
    return false;
  }

  Future<({String url, String? version, String? name, String subscriptionUrl})?>
  _findSubscriptionPlugin(String filePath, String pluginName) async {
    final subs = subscriptionsReader?.call() ?? const [];
    if (filePath.isEmpty || !filePath.startsWith('http')) return null;
    for (final sub in subs) {
      if (sub.url.isEmpty) continue;
      final items = await _getSubscriptionItems(sub.url);
      for (final item in items) {
        if (_matchSubscriptionItem(item, filePath, pluginName)) {
          return (
            url: item.url,
            version: item.version,
            name: item.name,
            subscriptionUrl: sub.url,
          );
        }
      }
    }
    return null;
  }

  Future<PluginUpdateCheckResult?> checkPluginUpdate(
    PluginSource source,
  ) async {
    if (await PluginPreferences.getSkipUpdateCheck(source.id)) {
      return null;
    }

    final subPlugin = await _findSubscriptionPlugin(
      source.sourceUrl,
      source.name,
    );
    final subVersion = subPlugin?.version;
    if (subPlugin != null && subVersion != null) {
      final hasUpdate = compareVersions(subVersion, source.version) > 0;
      if (!hasUpdate) {
        return PluginUpdateCheckResult(
          hasUpdate: false,
          currentVersion: source.version,
          newVersion: subVersion,
          updateUrl: subPlugin.url,
        );
      }
      final newScript = await fetchPluginScript(subPlugin.url);
      if (newScript != null && newScript.isNotEmpty) {
        return PluginUpdateCheckResult(
          hasUpdate: true,
          currentVersion: source.version,
          newVersion: subVersion,
          newScript: newScript,
          updateUrl: subPlugin.url,
        );
      }
    }

    String? updateUrl;

    if (source.format.usesMfSandbox) {
      final script = await engine.store.readScript(source.id);
      if (script != null) {
        updateUrl = _extractMusicFreeSrcUrl(script);
      }
      if (updateUrl == null && source.sourceUrl.startsWith('http')) {
        updateUrl = source.sourceUrl;
      }
    } else {
      if (source.sourceUrl.startsWith('http')) {
        updateUrl = source.sourceUrl;
      } else {
        final script = await engine.store.readScript(source.id);
        if (script != null) {
          final info = engine.parseLxScriptInfo(script);
          final homepage = info['homepage'];
          if (homepage is String && homepage.isNotEmpty) {
            updateUrl = homepage;
          }
        }
      }
    }

    if (updateUrl == null || updateUrl.isEmpty) return null;

    final newScript = await fetchPluginScript(updateUrl);
    if (newScript == null || newScript.isEmpty) return null;

    if (source.format.usesMfSandbox && source.id.isNotEmpty) {
      final newHash = sha256.convert(utf8.encode(newScript)).toString();
      if (newHash == source.id) {
        return PluginUpdateCheckResult(
          hasUpdate: false,
          currentVersion: source.version,
          newVersion: source.version,
          updateUrl: updateUrl,
        );
      }
    }

    String newVersion = '';
    if (source.format.usesMfSandbox) {
      newVersion = _extractMusicFreeVersion(newScript) ?? '';
    } else {
      newVersion = engine.parseLxScriptInfo(newScript)['version'] ?? '';
    }
    if (newVersion.isEmpty) return null;

    final hasUpdate = compareVersions(newVersion, source.version) > 0;
    return PluginUpdateCheckResult(
      hasUpdate: hasUpdate,
      currentVersion: source.version,
      newVersion: newVersion,
      newScript: hasUpdate ? newScript : null,
      updateUrl: updateUrl,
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
        // 旧记录此时仍在列表中，先取其 sortOrder（老数据无该字段时用当前
        // 列表位置兜底），移除旧插件后让新插件继承该位置。
        final oldSources = manager.sources;
        final oldIndex = oldSources.indexWhere((s) => s.id == source.id);
        final oldOrder = oldIndex >= 0
            ? (oldSources[oldIndex].sortOrder ?? oldIndex)
            : null;
        await manager.remove(source.id);
        if (oldOrder != null) {
          await manager.inheritSortOrder(newSource.id, oldOrder);
        }
        // 更新即换 id：云端仍存的旧脚本会被下轮「先拉后推」的下载按 id
        // 原样恢复回来，旧脚本一跑又自报更新，弹窗反复出现（#666888）。
        // 落墓碑让下载跳过恢复，并顺手清理云端残留。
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
        // 订阅归属本地无法廉价确定；仅一个订阅时直接下发（server 端
        // 按 srcUrl / 条目名匹配订阅清单，服务端带 8 分钟解析缓存）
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
