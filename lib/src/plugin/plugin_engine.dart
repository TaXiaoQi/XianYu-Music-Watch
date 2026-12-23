import 'dart:async';
import 'dart:convert';

import 'package:xianyu_client_shared/plugin_engine_core.dart';
import 'package:xianyu_client_shared/plugin_engine_exceptions.dart';
import 'package:xianyu_client_shared/plugin_quality_rules.dart';

import '../core/application_logger.dart';
import '../core/json_parse.dart';
import '../core/media_url.dart';
import '../i18n/i18n.dart';
import '../rust/api.dart' as frb;

import 'plugin_host_fallback.dart';
import 'plugin_models.dart';
import 'plugin_store.dart';

export 'package:xianyu_client_shared/plugin_engine_exceptions.dart';

part 'plugin_engine_helpers.dart';
part 'plugin_engine_loading.dart';
part 'plugin_engine_lyrics.dart';
part 'plugin_engine_media.dart';
part 'plugin_engine_rules.dart';

/// 插件引擎：MusicFree/LX/Baka 沙箱加载、调用、熔断、缓存与音质解析。
class PluginEngine {
  final String dataDir;
  final PluginStore store;

  Future<Map<String, String>> Function(String pluginId)? userVarsProvider;

  final Set<String> _ready = {};

  final Map<String, Future<Map<String, dynamic>?>> _ensureLock = {};

  final Map<String, Map<String, dynamic>> _metadata = {};

  final Map<String, String> _aliases = {};

  // LX 插件自报更新（updateAlert）广播流
  final StreamController<LxUpdateAlertPayload> _lxAlertController =
      StreamController<LxUpdateAlertPayload>.broadcast();

  /// LX 插件自报更新事件流（会话内按指纹去重由 UI 层负责）。
  Stream<LxUpdateAlertPayload> get lxUpdateAlertStream =>
      _lxAlertController.stream;

  void _emitLxUpdateAlerts(List<LxUpdateAlertPayload> alerts) {
    if (alerts.isEmpty || _lxAlertController.isClosed) return;
    for (final alert in alerts) {
      _lxAlertController.add(alert);
    }
  }

  static const Duration _lxUrlCacheTtl = Duration(minutes: 10);
  final Map<
    String,
    ({
      String url,
      String type,
      Map<String, String>? headers,
      DateTime expiresAt,
    })
  >
  _lxUrlCache = {};

  final Map<String, Future<Map<String, dynamic>?>> _lxUrlInflight = {};

  static const int _requestTimeout = 30000;
  static const int _lyricTimeout = 8000;
  static const int _maxPluginSize = 2 * 1024 * 1024;

  String? normalizeQuality(dynamic raw) =>
      PluginEngine.normalizeQualityKey(raw);

  List<String> get bakaQualityLadder => PluginEngine.qualityLadder;

  String pluginQualityString(String q) =>
      PluginEngine.qualityKeyToPluginString(q);

  ResolvedMediaUrl? extractPlayableUrl(
    dynamic response, {
    String? requestedKey,
  }) => PluginEngine.extractMfPlayableUrl(response, requestedKey: requestedKey);

  bool isAuthFailure(String msg) => PluginEngine.isAuthFailureMessage(msg);

  String? bakaLegacyQuality(String q) {
    try {
      final rust = frb.bakaToMfQuality(q: q);
      if (rust != null) return rust;
    } catch (_) {
      // native 库未加载：回退共享 fallback 常量
    }
    return pluginQualityBakaLegacyFallback[q];
  }

  List<String> bakaQualityCandidates(
    String preferred,
    String fallback,
    Set<String> declaredKeys,
  ) => pluginBakaQualityCandidatesFallback(
    preferred,
    fallback,
    declaredKeys,
    ladder: qualityLadder,
  );

  PluginEngine(this.dataDir, this.store);

  // ==================== 服务端格式规则下发（plugin_format_rules） ====================

  /// 统一 /api action 调用签名（复用登录态 token 通道）。
  static Future<Map<String, dynamic>> Function(
    String action,
    Map<String, dynamic> body,
  )?
  serverActionProvider;

  static String? get formatRulesVersion =>
      _PluginFormatRules.formatRulesVersion;

  static Future<void> ensureFormatRules({bool force = false}) =>
      _PluginFormatRules.ensureFormatRules(force: force);

  static Map<String, dynamic>? get _formatRules =>
      _PluginFormatRules._formatRules;

  static void ensureErrorPatterns() => _PluginFormatRules.ensureErrorPatterns();

  String _resolveId(String pluginId) => _aliases[pluginId] ?? pluginId;
  bool isReady(String pluginId) => _ready.contains(_resolveId(pluginId));

  Map<String, dynamic>? metadataOf(String pluginId) =>
      _metadata[_resolveId(pluginId)];

  void linkAlias(String aliasId, String targetId) {
    if (aliasId.isEmpty || targetId.isEmpty || aliasId == targetId) return;
    if (!_ready.contains(targetId)) return;
    _aliases[aliasId] = targetId;
  }

  // ==================== LX 请求协议 ====================

  static String lxQualityKeyFor(String q) => pluginLxQualityKeyFor(q);

  Future<dynamic> lxRequest(
    PluginSource source,
    String action,
    Map<String, dynamic> data, {
    int timeoutMs = _requestTimeout,
  }) => runPluginLxRequest(
    source: source,
    action: action,
    data: data,
    timeoutMs: timeoutMs,
    circuit: pluginEngineCircuit,
    ensureLoaded: () => ensureLoaded(source),
    call: call,
    isSongLevelError: isSongLevelError,
  );

  // ====== 音质（单点逻辑在 Rust core，内置常量留 fallback） ======

  /// 内置 fallback：Rust 不可用（测试环境/加载失败）时的兜底常量。
  static const List<String> _qualityLadder = pluginQualityLadderFallback;

  static const Map<String, String> _qualityAliases =
      pluginQualityAliasesFallback;

  /// Rust 侧调用状态：null=未探测，true=可用，false=不可用（走内置 fallback）。
  static bool? _rustQualityOk;

  /// Rust 音质梯子缓存（一次成功后不再重复调用）。
  static List<String>? _rustLadder;

  static T? _rustQualityCall<T>(T? Function() call) {
    if (_rustQualityOk == false) return null;
    try {
      final r = call();
      _rustQualityOk = true;
      return r;
    } catch (_) {
      // 测试环境或 native 库未加载：降级内置实现
      _rustQualityOk = false;
      return null;
    }
  }

  /// 梯子（Rust 缓存优先，fallback 内置常量）。
  static List<String> get _ladder => _rustLadder ?? _qualityLadder;

  static String? _normalizeQualityKey(dynamic raw) {
    if (raw is! String) return null;
    final normalized = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('-', '_');
    if (normalized.isEmpty) return null;
    // 单点实现在 Rust core（normalize_quality_key），失败回退内置表
    final rust = _rustQualityCall(
      () => frb.normalizeQualityKey(raw: normalized),
    );
    if (rust != null) return rust;
    return _qualityLadder.contains(normalized)
        ? normalized
        : _qualityAliases[normalized];
  }

  static String? normalizeQualityKey(dynamic raw) => _normalizeQualityKey(raw);

  static String _qualityKeyToPluginString(String q) =>
      _rustQualityCall(() => frb.qualityKeyToPluginString(q: q)) ??
      (q == 'mgg' ? '96k' : q);

  static List<String> get qualityLadder {
    if (_rustLadder == null) {
      final v = _rustQualityCall(frb.qualityLadder);
      if (v != null && v.isNotEmpty) _rustLadder = List<String>.from(v);
    }
    return _rustLadder ?? _qualityLadder;
  }

  static String qualityKeyToPluginString(String q) =>
      _qualityKeyToPluginString(q);

  static bool _isLossless(String q) =>
      _ladder.indexOf(q) >= _ladder.indexOf('flac');

  /// 梯子排名 → MusicFree 档位。单点实现在 Rust core
  /// （quality_key_to_mf_quality），失败回退内置逻辑（与 Core 逐字一致）。
  static String _qualityKeyToMfQuality(String q) =>
      _rustQualityCall(() => frb.qualityKeyToMfQuality(q: q)) ??
      _localQualityKeyToMfQuality(q);

  /// 本地 fallback：梯子排名 → MF 档位（对齐 Core quality.rs）。
  static String _localQualityKeyToMfQuality(String q) =>
      pluginQualityKeyToMfQualityFallback(q);

  static String qualityKeyToMfQuality(String q) => _qualityKeyToMfQuality(q);

  static const List<String> _mfQualityOrder = pluginMfQualityOrder;

  static List<String> _musicFreeQualityCandidates(
    String preferred,
    String fallback,
    Set<String> declaredKeys,
  ) {
    final baseMf = _qualityKeyToMfQuality(preferred);
    if (fallback == 'pause') return [baseMf];
    final baseIdx = _mfQualityOrder.indexOf(baseMf);
    final order = <String>[baseMf];
    for (var i = baseIdx + 1; i < _mfQualityOrder.length; i++) {
      order.add(_mfQualityOrder[i]);
    }
    for (var i = baseIdx - 1; i >= 0; i--) {
      order.add(_mfQualityOrder[i]);
    }
    return order;
  }

  /// mf 插件原生音质候选：单点实现在 Rust core
  /// （mf_native_candidates：无损档位后插 `super`、声明键归一比对、
  /// declared 为空只取首个候选），Rust 不可用时回退内置实现。
  static List<String> _musicFreeNativeCandidates(
    String preferred,
    String fallback,
    Set<String> declaredKeys,
  ) {
    try {
      final rust = frb.mfNativeCandidates(
        preferred: preferred,
        policy: fallback,
        declaredKeys: declaredKeys.toList(),
      );
      if (rust.isNotEmpty) return rust;
    } catch (_) {
      // native 库未加载：走内置 fallback
    }
    final ladderDesc = _ladder.reversed.toList();
    final candidates = <String>[];
    final seen = <String>{};
    void add(String qk) {
      final pluginQ = _qualityKeyToPluginString(qk);
      if (seen.add(pluginQ)) candidates.add(pluginQ);
      if (_isLossless(qk) && seen.add('super')) candidates.add('super');
    }

    if (fallback == 'pause') {
      add(preferred);
    } else if (fallback == 'higher') {
      final start = _ladder.indexOf(preferred);
      if (start >= 0) {
        for (var i = start; i < _ladder.length; i++) {
          add(_ladder[i]);
        }
      } else {
        add(preferred);
      }
    } else {
      final start = ladderDesc.indexOf(preferred);
      if (start >= 0) {
        for (var i = start; i < ladderDesc.length; i++) {
          add(ladderDesc[i]);
        }
      } else {
        add(preferred);
      }
    }

    if (declaredKeys.isNotEmpty) {
      final filtered = candidates.where((c) {
        final norm = _normalizeQualityKey(c);
        return norm != null && declaredKeys.contains(norm);
      }).toList();
      if (filtered.isNotEmpty) return filtered;
    }
    return candidates.take(1).toList();
  }

  static const int authBanThreshold = _PluginAuthCircuit.authBanThreshold;
  static const Duration authBanTtlBase = _PluginAuthCircuit.authBanTtlBase;
  static const Duration authBanTtlMax = _PluginAuthCircuit.authBanTtlMax;
  static const Duration deterministicBanTtl =
      _PluginAuthCircuit.deterministicBanTtl;
  static const Duration capabilityBanTtl = _PluginAuthCircuit.capabilityBanTtl;

  static Duration banTtlForTest(int streak) =>
      _PluginAuthCircuit.banTtlForTest(streak);

  static bool isAuthBanned(String pluginId) =>
      _PluginAuthCircuit.isAuthBanned(pluginId);

  static bool isAuthFailureMessage(String msg) =>
      _PluginAuthCircuit.isAuthFailureMessage(msg);

  static bool isCapabilityFailureMessage(String msg) =>
      _PluginAuthCircuit.isCapabilityFailureMessage(msg);

  static ResolvedMediaUrl? extractMfPlayableUrl(
    dynamic response, {
    String? requestedKey,
  }) => extractPluginMfPlayableUrl(
    response,
    requestedKey: requestedKey,
    normalizeQuality: _normalizeQualityKey,
  );

  Future<Map<String, dynamic>?> getMusicUrl(
    PluginSource source,
    String sourceKey,
    Map<String, dynamic> songInfo,
    String quality,
  ) async {
    final response = await lxRequest(source, 'musicUrl', {
      'source': sourceKey,
      'type': lxQualityKeyFor(quality),
      'musicInfo': songInfo,
    });
    if (response == null) return null;

    String? url;
    String type = quality;
    Map<String, String>? headers;
    if (response is String) {
      url = response;
    } else if (response is Map) {
      final obj = response.cast<String, dynamic>();
      url = jsonStringOrNull(obj['url'] ?? obj['link'] ?? obj['playUrl']);
      if (obj['type'] != null) type = obj['type'].toString();
      final h = obj['headers'];
      if (h is Map) headers = h.cast<String, String>();
    }
    if (url == null ||
        url.isEmpty ||
        url.length > 2048 ||
        !RegExp(r'^https?:').hasMatch(url)) {
      AppLog.error(
        'plugin',
        '[musicUrl] ${source.name}/$sourceKey $quality 返回非法直链',
      );
      throw PluginEngineException('Invalid musicUrl response');
    }
    AppLog.info(
      'plugin',
      '[musicUrl] ${source.name}/$sourceKey $quality -> ${type == quality ? type : '$type(declared $quality)'}',
    );
    return {'type': type, 'url': url, 'headers': ?headers};
  }

  // ==================== LX 直链解析编排 ====================

  Future<String> _lxCacheSongId(
    Map<String, dynamic> songInfo,
    String quality,
  ) async {
    // core 单点（plugins::resolve_plan，三端同口径）；native 不可用回退 Dart 内置
    try {
      return await frb.pluginLxCacheSongId(
        songInfoJson: jsonEncode(songInfo),
        quality: quality,
      );
    } catch (e) {
      AppLog.debug('plugin', 'Core 缓存歌曲 ID 解析失败，回退 Dart: $e');
    }
    return pluginLxCacheSongIdFallback(songInfo, quality);
  }

  // ====== kg 分档 hash（对齐桌面端 lxUrlResolver.withKgQualityHash） ======

  /// kg 源按请求档位改写 hash：core 单点（plugins::resolve_plan），
  /// native 不可用回退共享 fallback。
  Future<Map<String, dynamic>> _kgQualityHashSongInfo(
    Map<String, dynamic> songInfo,
    String quality,
  ) async {
    try {
      final out = await frb.pluginKgQualityHashSongInfo(
        songInfoJson: jsonEncode(songInfo),
        quality: quality,
      );
      final decoded = jsonDecode(out);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (e) {
      AppLog.debug('plugin', 'Core kg 分档 hash 解析失败，回退 Dart: $e');
    }
    return pluginKgQualityHashSongInfoFallback(songInfo, quality);
  }
}
