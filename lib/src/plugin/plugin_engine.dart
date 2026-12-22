import 'dart:async';
import 'dart:convert';

import '../core/application_logger.dart';
import '../core/json_parse.dart';
import '../i18n/i18n.dart';
import '../player/media_url.dart';
import '../rust/api.dart' as frb;
import 'plugin_host_fallback.dart';
import 'plugin_models.dart';
import 'plugin_store.dart';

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

  static List<String> _errorPatternsWithFallback(
    String kind,
    List<String> fallback,
  ) => _PluginFormatRules._errorPatternsWithFallback(kind, fallback);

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

  static String lxQualityKeyFor(String q) => q == 'mgg' ? '128k' : q;

  Future<dynamic> lxRequest(
    PluginSource source,
    String action,
    Map<String, dynamic> data, {
    int timeoutMs = _requestTimeout,
  }) async {
    if (!source.enabled) return null;
    final info = await ensureLoaded(source);
    if (info == null) {
      AppLog.warn('plugin', '[lxRequest] ${source.name}/$action 跳过：插件未加载或未启用');
      return null;
    }
    final platformKey = (data['source'] ?? '').toString();
    final qualityKey = (data['type'] ?? '').toString();
    // 确定性失败负缓存短路（仅 musicUrl：歌词/封面与音质阶梯无关，能力缺失
    // 不代表歌词也被拒），与移动端一致
    if (action == 'musicUrl' &&
        (_PluginAuthCircuit._isDeterministicBanned(source.id) ||
            _PluginAuthCircuit._isCapabilityBanned(
              source.id,
              platformKey,
              qualityKey,
            ))) {
      AppLog.debug(
        'plugin',
        '[lxRequest] ${source.name}/$action 短路：失败冷却中 ($platformKey/$qualityKey)',
      );
      return null;
    }

    try {
      final response = await call(source.id, 'request', [
        {
          'source': data['source'],
          'action': action,
          'info': {
            'type': data['type'],
            'quality': data['type'],
            'musicInfo': data['musicInfo'],
          },
        },
      ], timeoutMs: timeoutMs);
      // 请求成功说明插件实例存活且链路可用：解除插件级确定性失败冷却
      _PluginAuthCircuit._clearDeterministicBan(source.id);
      AppLog.debug(
        'plugin',
        '[lxRequest] ${source.name}/$action source=${data['source']} type=${data['type']} 完成',
      );
      return response;
    } catch (e) {
      final msg = e is PluginEngineException ? e.message : e.toString();
      AppLog.warn('plugin', '[lxRequest] ${source.name}/$action 失败: $msg');
      // 失败记账（仅 musicUrl）：命中确定性/能力型特征才生效，60s 冷却内同请求短路
      if (action == 'musicUrl') {
        _PluginAuthCircuit._markDeterministicFailure(source.id, msg);
        _PluginAuthCircuit._markCapabilityFailure(
          source.id,
          platformKey,
          qualityKey,
          msg,
        );
      }
      if (action == 'lyric' &&
          RegExp(
            r'action\s+not\s+support|not\s+support',
            caseSensitive: false,
          ).hasMatch(msg)) {
        return null;
      }
      if (action == 'musicUrl' && isSongLevelError(msg)) {
        throw LxSongLevelError(msg);
      }
      return null;
    }
  }

  // ====== 音质（单点逻辑在 Rust core，内置常量留 fallback） ======

  /// 内置 fallback：Rust 不可用（测试环境/加载失败）时的兜底常量。
  static const List<String> _qualityLadder = [
    'mgg',
    '128k',
    '192k',
    '320k',
    'flac',
    'flac24bit',
    'hires',
    'vinyl',
    'dolby',
    'dts',
    'atmos',
    'atmos_plus',
    'atmos_pro',
    'master',
  ];

  static const Map<String, String> _qualityAliases = {
    '96k': 'mgg',
    'ogg96': 'mgg',
    'mgg': 'mgg',
    '128': '128k',
    '128k': '128k',
    '192': '192k',
    '192k': '192k',
    'ogg192': '192k',
    '320': '320k',
    '320k': '320k',
    'ogg320': '320k',
    'exhigh': '320k',
    'flac': 'flac',
    'sq': 'flac',
    'super': 'flac',
    'lossless': 'flac',
    'flac24': 'flac24bit',
    '24bit': 'flac24bit',
    '24bits': 'flac24bit',
    '24_bit': 'flac24bit',
    'flac24bit': 'flac24bit',
    'hires': 'hires',
    'hi-res': 'hires',
    'hi_res': 'hires',
    'hr': 'hires',
    'vinyl': 'vinyl',
    'dolby': 'dolby',
    'dts': 'dts',
    'atmos': 'atmos',
    'galaxy': 'atmos',
    'atmosplus': 'atmos_plus',
    'atmos_plus': 'atmos_plus',
    'atmos+': 'atmos_plus',
    'galaxy51': 'atmos_plus',
    'atmospro': 'atmos_pro',
    'atmos_pro': 'atmos_pro',
    'galaxy916': 'atmos_pro',
    'master': 'master',
  };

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
  static String _localQualityKeyToMfQuality(String q) {
    final rank = _ladder.indexOf(q);
    if (rank < 0) return 'standard';
    if (rank >= 5) return 'super';
    if (rank >= 4) return 'high';
    if (rank >= 3) return 'standard';
    return 'low';
  }

  static String qualityKeyToMfQuality(String q) => _qualityKeyToMfQuality(q);

  static const List<String> _mfQualityOrder = [
    'low',
    'standard',
    'high',
    'super',
  ];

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

  Future<dynamic> _callGetMediaSourceWithRetry(
    String pluginId,
    Map<String, dynamic> musicItem,
    String q,
  ) async {
    try {
      return await call(pluginId, 'getMediaSource', [musicItem, q]);
    } catch (e) {
      final msg = e is PluginEngineException ? e.message : e.toString();
      if (isUnsupportedQualityError(msg)) rethrow;
      // 鉴权失效不重试，直接抛出
      if (_PluginAuthCircuit.isAuthFailureMessage(msg)) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 800));
      return call(pluginId, 'getMediaSource', [musicItem, q]);
    }
  }

  static ResolvedMediaUrl? extractMfPlayableUrl(
    dynamic response, {
    String? requestedKey,
  }) {
    if (response == null) return null;
    bool notQqTrial(String url) => !isQqTrialMediaUrl(url);
    final requestedNorm = requestedKey == null
        ? null
        : _normalizeQualityKey(requestedKey);
    if (response is String) {
      return response.isNotEmpty &&
              response.length <= 2048 &&
              RegExp(r'^https?:').hasMatch(response) &&
              notQqTrial(response)
          ? ResolvedMediaUrl(url: response, quality: requestedNorm)
          : null;
    }
    if (response is Map) {
      final obj = response.cast<String, dynamic>();
      final url = jsonStringOrNull(obj['url'] ?? obj['link'] ?? obj['playUrl']);
      if (url != null &&
          url.isNotEmpty &&
          url.length <= 2048 &&
          RegExp(r'^https?:').hasMatch(url) &&
          notQqTrial(url)) {
        String? reported;
        final qField = obj['quality'] ?? obj['type'] ?? obj['actualQuality'];
        if (qField is String && qField.isNotEmpty) {
          reported = _normalizeQualityKey(qField);
        }
        final h = obj['headers'];
        // ekey（QMC2，base64）与 cek（CENC，32-hex）是两种加密体系，
        // 必须分开提取——不能 `??` 合并，否则 CENC 密钥会被当成 QMC2
        // ekey 解析而必然失败（与桌面端 bakaPluginManagerMedia 一致）。
        final ekey = jsonStringOrNull(obj['ekey']);
        final cek = jsonStringOrNull(obj['cek']);
        return ResolvedMediaUrl(
          url: url,
          headers: h is Map ? h.cast<String, String>() : null,
          quality: reported ?? requestedNorm,
          ekey: (ekey != null && ekey.isNotEmpty) ? ekey : null,
          cek: (cek != null && cek.isNotEmpty) ? cek : null,
        );
      }
    }
    return null;
  }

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
    final songmid = songInfo['songmid']?.toString() ?? '';
    switch (songInfo['source']?.toString() ?? '') {
      case 'kg':
        final types = songInfo['_types'];
        if (types is Map) {
          final entry = types[lxQualityKeyFor(quality)];
          final hash = entry is Map ? entry['hash'] : null;
          if (hash is String && hash.isNotEmpty) return hash;
        }
        final hash = songInfo['hash'];
        return hash is String && hash.isNotEmpty ? hash : songmid;
      case 'mg':
        final cid = songInfo['copyrightId'];
        return cid is String && cid.isNotEmpty ? cid : songmid;
      default:
        return songmid;
    }
  }

  // ====== kg 分档 hash（对齐桌面端 lxUrlResolver.withKgQualityHash） ======

  String _kgHashField(Map<String, dynamic> songInfo, String field) {
    final v = songInfo[field];
    return v is String ? v.trim() : '';
  }

  /// kg 源按请求档位改写 hash：core 单点（plugins::resolve_plan），
  /// native 不可用回退 Dart 内置实现。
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
    return _kgQualityHashSongInfoDart(songInfo, quality);
  }

  /// Dart 内置兜底实现（对齐桌面端 lxUrlResolver.withKgQualityHash）
  Map<String, dynamic> _kgQualityHashSongInfoDart(
    Map<String, dynamic> songInfo,
    String quality,
  ) {
    String selected = '';
    final types = songInfo['_types'];
    if (types is Map) {
      final entry = types[lxQualityKeyFor(quality)];
      if (entry is Map) {
        final hash = entry['hash'];
        if (hash is String && hash.trim().isNotEmpty) selected = hash.trim();
      }
    }
    if (selected.isEmpty) {
      switch (quality) {
        case '320k':
          selected = _kgHashField(songInfo, '320hash');
          break;
        case 'flac':
          selected = _kgHashField(songInfo, 'sqhash');
          if (selected.isEmpty) selected = _kgHashField(songInfo, 'SQFileHash');
          break;
        case 'flac24bit':
        case 'hires':
        case 'master':
        case 'vinyl':
        case 'dolby':
        case 'dts':
        case 'atmos':
        case 'atmos_plus':
        case 'atmos_pro':
          selected = _kgHashField(songInfo, 'ResFileHash');
          if (selected.isEmpty) {
            selected = _kgHashField(songInfo, 'origin_hash');
          }
          if (selected.isEmpty) selected = _kgHashField(songInfo, 'sqhash');
          if (selected.isEmpty) selected = _kgHashField(songInfo, 'SQFileHash');
          break;
        default:
          // 128k/192k/mgg 走默认 hash，无需改写
          return songInfo;
      }
    }
    if (selected.isEmpty) return songInfo;

    final adapted = Map<String, dynamic>.of(songInfo);
    adapted['hash'] = selected;
    switch (quality) {
      case '128k':
      case '192k':
      case 'mgg':
        adapted['sqhash'] = null;
        adapted['ResFileHash'] = null;
        break;
      case '320k':
        adapted['320hash'] = selected;
        adapted['sqhash'] = null;
        adapted['ResFileHash'] = null;
        break;
      case 'flac':
        adapted['sqhash'] = selected;
        break;
      default:
        adapted['ResFileHash'] = selected;
        adapted['sqhash'] = selected;
    }
    return adapted;
  }
}
