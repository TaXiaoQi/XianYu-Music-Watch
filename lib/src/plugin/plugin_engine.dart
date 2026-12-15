import 'dart:async';
import 'dart:convert';

import '../core/application_logger.dart';
import '../player/media_url.dart';
import '../rust/api.dart' as frb;
import '../i18n/i18n.dart';
import 'plugin_models.dart';
import 'plugin_host_fallback.dart';
import 'plugin_store.dart';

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

  static Map<String, dynamic>? _formatRules;
  static String? _formatRulesVersion;
  static DateTime _formatRulesAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _formatRulesTtl = Duration(hours: 6);

  static String? get formatRulesVersion => _formatRulesVersion;

  /// 拉取服务端格式判定规则（带 TTL + rulesVersion 缓存）。
  /// 失败静默：isLx/isBakaV2 判定回退内置规则。
  static Future<void> ensureFormatRules({bool force = false}) async {
    final invoker = serverActionProvider;
    if (invoker == null) return;
    final fresh = DateTime.now().difference(_formatRulesAt) < _formatRulesTtl;
    if (!force && _formatRules != null && fresh) return;
    try {
      final data = await invoker('plugin_format_rules', {});
      final version = data['rulesVersion']?.toString() ?? '';
      if (version.isEmpty) return;
      if (_formatRulesVersion == version && _formatRules != null && !force) {
        _formatRulesAt = DateTime.now();
        return;
      }
      _formatRulesVersion = version;
      _formatRules = data;
      _formatRulesAt = DateTime.now();
    } catch (_) {
      // 未登录/网络失败：保持内置规则
    }
  }

  // ==================== 插件错误识别正则（Core error_patterns 三端单点） ====================

  /// Core plugins::error_patterns 常量缓存（引擎创建后首次调用时拉取一次，
  /// 参照 ensureFormatRules 模式；Rust 未就绪/调用失败回退 Dart 内置常量）。
  static Map<String, List<String>>? _coreErrorPatternsCache;
  static bool _coreErrorPatternsTried = false;

  static const List<String> _coreErrorPatternKinds = [
    'quality_unsupported',
    'platform_banned',
    'capability',
    'auth_fail',
    'deterministic_failure',
    'quality_banned',
  ];

  static List<String>? _coreErrorPatterns(String kind) {
    if (!_coreErrorPatternsTried) {
      _coreErrorPatternsTried = true;
      try {
        _coreErrorPatternsCache = {
          for (final k in _coreErrorPatternKinds)
            k: frb.pluginErrorPatterns(kind: k),
        };
      } catch (_) {
        _coreErrorPatternsCache = null;
      }
    }
    return _coreErrorPatternsCache?[kind];
  }

  /// Core 常量优先，空/失败回退 fallback（内置 Dart 正则表）。
  static List<String> _errorPatternsWithFallback(
    String kind,
    List<String> fallback,
  ) =>
      _coreErrorPatterns(kind) ?? fallback;

  /// 预热 Core 错误正则缓存（引擎创建时调用一次；同步调用失败静默，
  /// 各判定函数回退内置常量）。
  static void ensureErrorPatterns() {
    _coreErrorPatterns('quality_unsupported');
  }

  static bool _matchesAnyPattern(String msg, List<String> patterns) {
    for (final pattern in patterns) {
      if (RegExp(pattern, caseSensitive: false).hasMatch(msg)) return true;
    }
    return false;
  }

  String _resolveId(String pluginId) => _aliases[pluginId] ?? pluginId;
  bool isReady(String pluginId) => _ready.contains(_resolveId(pluginId));

  Map<String, dynamic>? metadataOf(String pluginId) =>
      _metadata[_resolveId(pluginId)];

  void linkAlias(String aliasId, String targetId) {
    if (aliasId.isEmpty || targetId.isEmpty || aliasId == targetId) return;
    if (!_ready.contains(targetId)) return;
    _aliases[aliasId] = targetId;
  }

  // ==================== 脚本格式检测 / 头信息解析 ====================

  bool isLxPluginScript(String script) {
    final trimmed = script.trim();

    final hasMusicFreeExport =
        RegExp(r'\bmodule\.exports\s*[.=]').hasMatch(trimmed) ||
        RegExp(r'\bexports\s*\.\s*default\s*=').hasMatch(trimmed);
    final hasMusicFreePlatform = RegExp(
      r"""\bplatform\s*[=:]\s*['"]""",
    ).hasMatch(trimmed);
    final hasMusicFreeSearch = RegExp(
      r"""\bsearch\s*[=:]\s*function|\.search\s*=\s*(async\s+)?\(""",
    ).hasMatch(trimmed);

    if (hasMusicFreeExport || (hasMusicFreePlatform && hasMusicFreeSearch)) {
      return false;
    }

    // 服务端下发规则优先（ensureFormatRules 缓存），未拉到/为空回退内置
    final lxPatterns = _formatRules?['lxPatterns'];
    if (lxPatterns is List && lxPatterns.isNotEmpty) {
      for (final entry in lxPatterns) {
        if (entry is! Map) continue;
        final pattern = entry['pattern']?.toString() ?? '';
        if (pattern.isEmpty) continue;
        if (!RegExp(pattern).hasMatch(trimmed)) continue;
        final require = entry['require']?.toString() ?? '';
        if (require.isNotEmpty && !RegExp(require).hasMatch(trimmed)) {
          continue;
        }
        return true;
      }
      return false;
    }

    if (RegExp(r'\blx\s*\.\s*(on|send)\s*\(').hasMatch(trimmed)) return true;
    if (RegExp(r'EVENT_NAMES\s*\.\s*request').hasMatch(trimmed)) return true;
    if (RegExp(r"""globalThis\s*\[\s*['"]lx['"]\s*]""").hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'globalThis\s*\.\s*lx\b').hasMatch(trimmed)) return true;
    if (RegExp(r'globalThis').hasMatch(trimmed) &&
        RegExp(r'\bEVENT_NAMES\b').hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'SERVER_SCRIPT_CONFIG').hasMatch(trimmed)) return true;
    if (RegExp(
      r'\\u0053\\u0043\\u0052\\u0049\\u0050\\u0054\\u005f\\u004d\\u0044\\u0035',
    ).hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'\\u006c\\u0078').hasMatch(trimmed) &&
        RegExp(
          r'\\u0067\\u006c\\u006f\\u0062\\u0061\\u006c\\u0054\\u0068\\u0069\\u0073',
        ).hasMatch(trimmed)) {
      return true;
    }
    // 新一代 VM 加壳混淆插件（如 ikun 等加密音源）：脚本体被 VM 字节码
    // 完全隐藏，但头部保留明文模板常量 SCRIPT_MD5 / MUSIC_QUALITY
    if (RegExp(r'SCRIPT_MD5|MUSIC_QUALITY\s*=').hasMatch(trimmed)) {
      return true;
    }
    return false;
  }

  /// animemusic/1 格式识别（meta + call 统一入口）
  bool isAnimePluginScript(String script) =>
      RegExp(r"""["']animemusic\/1["']""").hasMatch(script);

  /// Baka V2 插件：首行精确等于标记（服务端下发 bakaV2Marker 优先，
  /// 默认 `// @baka-provider 2`，允许 BOM/\r）
  bool isBakaV2PluginScript(String script) {
    var body = script.startsWith('\uFEFF') ? script.substring(1) : script;
    final nl = body.indexOf('\n');
    final first = nl < 0 ? body : body.substring(0, nl);
    final marker =
        (_formatRules?['bakaV2Marker'] as String?)?.trim() ?? '';
    final effective = marker.isNotEmpty ? marker : '// @baka-provider 2';
    return first.replaceAll('\r', '') == effective;
  }

  Map<String, String> parseLxScriptInfo(String script) {
    final match = RegExp(r'^/\*[\S|\s]+?\*/').firstMatch(script);
    final result = <String, String>{};
    if (match == null) return result;
    final header = match.group(0)!;
    final rxp = RegExp(r'^\s?\*\s?@(\w+)\s(.+)$');
    for (final line in header.split(RegExp(r'\r?\n'))) {
      final m = rxp.firstMatch(line);
      if (m == null) continue;
      result[m.group(1)!] = m.group(2)!.trim();
    }
    return result;
  }

  // ==================== 加载 ====================

  Future<Map<String, dynamic>?> loadLx(
    String pluginId,
    String script, {
    Map<String, String>? scriptInfo,
  }) async {
    final bytes = utf8.encode(script);
    if (bytes.length > _maxPluginSize) {
      throw PluginEngineException(tr('插件大小超过 2MB'));
    }
    if (script.trim().isEmpty) {
      throw PluginEngineException(tr('插件内容为空'));
    }

    final result = EngineLoadResult.fromJsonString(
      await frb.pluginEngineLoadLx(
        dataDir: dataDir,
        pluginId: pluginId,
        script: script,
        scriptInfoJson: jsonEncode(scriptInfo ?? {}),
      ),
    );
    _emitLogs(result.logs);
    _emitLxUpdateAlerts(result.lxUpdateAlerts);
    if (!result.ok) {
      _ready.remove(pluginId);
      throw PluginEngineException(result.error ?? tr('LX 插件初始化失败'));
    }
    _ready.add(pluginId);
    _metadata[pluginId] = result.metadata ?? {};
    return result.metadata;
  }

  Future<Map<String, dynamic>?> loadMusicFree(
    String pluginId,
    String script, {
    Map<String, String>? userVars,
  }) async {
    final bytes = utf8.encode(script);
    if (bytes.length > _maxPluginSize) {
      throw PluginEngineException(tr('插件大小超过 2MB'));
    }
    if (script.trim().isEmpty) {
      throw PluginEngineException(tr('插件内容为空'));
    }

    final result = EngineLoadResult.fromJsonString(
      await frb.pluginEngineLoadMusicfree(
        dataDir: dataDir,
        pluginId: pluginId,
        script: script,
        userVarsJson: jsonEncode(userVars ?? {}),
      ),
    );
    _emitLogs(result.logs);
    _emitLxUpdateAlerts(result.lxUpdateAlerts);
    if (!result.ok) {
      _ready.remove(pluginId);
      throw PluginEngineException(result.error ?? tr('插件加载失败'));
    }
    _ready.add(pluginId);
    _metadata[pluginId] = result.metadata ?? {};
    return result.metadata;
  }

  Future<dynamic> call(
    String pluginId,
    String method,
    List<dynamic> args, {
    int timeoutMs = _requestTimeout,
    Map<String, String>? userVars,
  }) async {
    final sandboxId = _resolveId(pluginId);
    if (!_ready.contains(sandboxId)) {
      throw PluginEngineException(
        tr('插件实例不存在: {pluginId}', {'pluginId': pluginId}),
      );
    }
    if (method == 'request' && isAuthBanned(sandboxId)) {
      final until = _authBannedUntil[sandboxId];
      throw PluginEngineException(
        tr('音源鉴权失效已临时熔断（{wait}后自动重试）: {pluginId}', {
          'wait': until == null ? '稍后' : _banWaitLabel(until),
          'pluginId': sandboxId,
        }),
      );
    }
    final result = EngineCallResult.fromJsonString(
      await frb.pluginEngineCall(
        dataDir: dataDir,
        pluginId: sandboxId,
        method: method,
        argsJson: jsonEncode(_toCloneableArgs(args)),
        userVarsJson: userVars == null ? null : jsonEncode(userVars),
        timeoutMs: BigInt.from(timeoutMs),
      ),
    );
    _emitLogs(result.logs);
    _emitLxUpdateAlerts(result.lxUpdateAlerts);
    if (!result.ok) {
      final err = result.error ?? tr('方法调用失败');
      if (method == 'request' && isAuthFailureMessage(err)) {
        _markAuthFailure(sandboxId, err);
      }
      throw PluginEngineException(err);
    }
    if (method == 'request') _authFailStreak[sandboxId] = 0;
    return result.data;
  }

  Future<Map<String, dynamic>?> ensureLoaded(PluginSource source) async {
    if (!source.enabled) return null;
    final id = _resolveId(source.id);
    if (_ready.contains(id)) return _metadata[id];

    final existing = _ensureLock[source.id];
    if (existing != null) return existing;

    final future = _doEnsureLoaded(source);
    _ensureLock[source.id] = future;
    try {
      return await future;
    } finally {
      _ensureLock.remove(source.id);
    }
  }

  Future<Map<String, dynamic>?> _doEnsureLoaded(PluginSource source) async {
    try {
      final script = await store.readScript(source.id);
      if (script == null || script.isEmpty) {
        AppLog.warn('plugin', '${source.name}(${source.id}) 脚本为空或不存在');
        return null;
      }
      final isLx = source.format == PluginFormat.lx;
      final info = isLx
          ? await loadLx(
              source.id,
              script,
              scriptInfo: parseLxScriptInfo(script),
            )
          : await loadMusicFree(
              source.id,
              script,
              userVars: await userVarsProvider?.call(source.id),
            );
      if (info != null) {
        AppLog.info(
          'plugin',
          '${source.name}(${source.id}) 加载成功 (${source.format.value})',
        );
      }
      if (info != null && info['id'] != null && info['id'] != source.id) {
        final newId = info['id'].toString();
        if (_ready.contains(newId)) {
          linkAlias(source.id, newId);
        }
      }
      return info;
    } catch (e) {
      AppLog.error('plugin', '${source.name}(${source.id}) 加载失败: $e');
      return null;
    }
  }

  // ==================== 可播放能力 ====================

  Future<bool> canPlayMusic(PluginSource source) async {
    if (!source.enabled) return false;
    try {
      final meta = await ensureLoaded(source);
      if (meta == null) return false;
      if (source.format.usesMfSandbox) {
        final methods = meta['_availableMethods'];
        return methods is List && methods.contains('getMediaSource');
      }
      final sources = meta['sources'];
      if (sources is! Map) return false;
      for (final v in sources.values) {
        if (v is! Map) continue;
        if (v['type'] is String && v['type'] != 'music') continue;
        final actions = v['actions'];
        if (actions is List && actions.contains('musicUrl')) return true;
      }
      return false;
    } catch (_) {
      // 解析兜底：元数据结构异常时按不可播放处理
      return false;
    }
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
        (_isDeterministicBanned(source.id) ||
            _isCapabilityBanned(source.id, platformKey, qualityKey))) {
      AppLog.debug('plugin',
          '[lxRequest] ${source.name}/$action 短路：失败冷却中 ($platformKey/$qualityKey)');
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
      _clearDeterministicBan(source.id);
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
        _markDeterministicFailure(source.id, msg);
        _markCapabilityFailure(source.id, platformKey, qualityKey, msg);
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

  // ==================== 音质（单点逻辑在 Rust core，内置常量留 fallback） ====================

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
  static List<String> get _ladder =>
      _rustLadder ??
      _qualityLadder;

  static String? _normalizeQualityKey(dynamic raw) {
    if (raw is! String) return null;
    final normalized = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('-', '_');
    if (normalized.isEmpty) return null;
    // 单点实现在 Rust core（normalize_quality_key），失败回退内置表
    final rust = _rustQualityCall(() => frb.normalizeQualityKey(raw: normalized));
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
      final v = _rustQualityCall(() => frb.qualityLadder());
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
      _rustQualityCall(
            () => frb.qualityKeyToMfQuality(q: q),
          ) ??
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

  /// mf 协议歌曲条目归一化：rawData 展开、platform/title/artist/id 补齐。
  /// mf 与 baka 两条 arm 共用的宿主设施（本方法不含任何 baka 分支）。
  Map<String, dynamic> prepareMusicItem(
    PluginSource source,
    Map<String, dynamic> songInfo,
  ) {
    final raw = songInfo['rawData'];
    final musicItem = raw is Map<String, dynamic>
        ? Map<String, dynamic>.from(raw)
        : Map<String, dynamic>.from(songInfo);
    if (musicItem['platform'] == null) {
      musicItem['platform'] = source.name;
    }
    if (!musicItem.containsKey('title') && songInfo.containsKey('name')) {
      musicItem['title'] = songInfo['name'];
    }
    if (!musicItem.containsKey('artist') && songInfo.containsKey('singer')) {
      musicItem['artist'] = songInfo['singer'];
    }
    if (!musicItem.containsKey('id') && songInfo.containsKey('songmid')) {
      musicItem['id'] = songInfo['songmid'];
    }
    if (!musicItem.containsKey('songmid') && songInfo.containsKey('songmid')) {
      musicItem['songmid'] = songInfo['songmid'];
    }
    return musicItem;
  }

  Future<ResolvedMediaUrl?> getMusicFreeUrl(
    PluginSource source,
    Map<String, dynamic> songInfo, {
    String preferred = '320k',
    String fallback = 'lower',
  }) async {
    await ensureLoaded(source);
    final meta = metadataOf(source.id);
    final declaredRaw = meta?['supportedQualities'];
    final declaredKeys = <String>{};
    if (declaredRaw is List) {
      for (final dq in declaredRaw) {
        final norm = _normalizeQualityKey(dq);
        if (norm != null) declaredKeys.add(norm);
      }
    }

    final musicItem = prepareMusicItem(source, songInfo);

    final tryQs = _musicFreeQualityCandidates(
      preferred,
      fallback,
      declaredKeys,
    );
    var unsupportedQuality = false;
    for (final q in tryQs) {
      try {
        final response = await _callGetMediaSourceWithRetry(
          source.id,
          musicItem,
          q,
        );
        final url = extractMfPlayableUrl(response, requestedKey: q);
        if (url != null) return url;
      } catch (e) {
        final msg = e is PluginEngineException ? e.message : e.toString();
        if (isUnsupportedQualityError(msg)) unsupportedQuality = true;
        // 鉴权失效（卡密/401）时剩余档位必然失败，直接终止
        if (isAuthFailureMessage(msg)) rethrow;
      }
    }

    if (unsupportedQuality) {
      final tried = tryQs.toSet();
      for (final q in _musicFreeNativeCandidates(
        preferred,
        fallback,
        declaredKeys,
      )) {
        if (tried.contains(q)) continue;
        try {
          final response = await _callGetMediaSourceWithRetry(
            source.id,
            musicItem,
            q,
          );
          final url = extractMfPlayableUrl(response, requestedKey: q);
          if (url != null) return url;
        } catch (e) {
          AppLog.debug('plugin', '候选音质 $q 获取失败: $e');
        }
      }
    }
    return null;
  }

  // ==================== 鉴权失效熔断（口径单点：Core failure_ledger） ====================
  // TTL 数值由 Core fixture（test/fixtures/core/failure_ledger_policy.json）
  // 防漂移测试锁定（test/failure_ledger_policy_test.dart）。统一口径行为变化：
  // 上限原 5min → 600s（Mobile 源级持久失败档 10min 映射为 Auth 递增上限），
  // 低 streak（第 5 次起 30s 逐级翻倍）行为不变。
  static final Map<String, DateTime> _authBannedUntil = {};
  static final Map<String, int> _authFailStreak = {};
  static const int authBanThreshold = 5;
  static const Duration authBanTtlBase = Duration(seconds: 30);
  static const Duration authBanTtlMax = Duration(seconds: 600);
  static const Duration deterministicBanTtl = Duration(seconds: 60);
  static const Duration capabilityBanTtl = Duration(seconds: 60);
  static const Duration _authBanTtlBase = authBanTtlBase;
  static const Duration _authBanTtlMax = authBanTtlMax;
  static const int _authBanThreshold = authBanThreshold;

  /// 指数退避：30s → 1m → 2m → … → 600s 封顶（Core failure_ledger ban_ttl 表）。
  /// 阈值前返回零（Core 语义：只记账不熔断；调用方已由 streak>=threshold 守卫）。
  /// 偶发鉴权抖动快速恢复，持续失效时逐级拉长挡连环刷（与移动端/桌面端一致）。
  static Duration _banTtlFor(int streak) {
    if (streak < _authBanThreshold) return Duration.zero;
    final doublings = (streak - _authBanThreshold).clamp(0, 8);
    final secs = _authBanTtlBase.inSeconds << doublings;
    return secs >= _authBanTtlMax.inSeconds
        ? _authBanTtlMax
        : Duration(seconds: secs);
  }

  /// 测试钩子：Core failure_ledger ban_ttl 递增向量防漂移核对。
  // ignore: unused_element
  static Duration banTtlForTest(int streak) => _banTtlFor(streak);

  static String _banWaitLabel(DateTime until) {
    final secs = until.difference(DateTime.now()).inSeconds.clamp(1, 3600);
    if (secs < 60) return '$secs 秒';
    return '${(secs / 60).ceil()} 分钟';
  }

  static bool isAuthBanned(String pluginId) {
    final until = _authBannedUntil[pluginId];
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _authBannedUntil.remove(pluginId);
      _authFailStreak[pluginId] = 0;
      return false;
    }
    return true;
  }

  static void _markAuthFailure(String pluginId, String msg) {
    // 能力型报错（账号/卡密不支持某平台或音质）：与鉴权无关，不计入鉴权熔断，
    // 否则「卡密不支持该平台或音质」会把卡密实际可用的平台也一并熔断（与移动端一致）
    if (isCapabilityFailureMessage(msg)) return;
    // 熔断期间被挡住的重试会再次走到这里（错误同样含鉴权关键词），
    // 不刷新熔断截止时间，否则「一直点播放就永远熔断」。
    if (isAuthBanned(pluginId)) return;
    final streak = (_authFailStreak[pluginId] ?? 0) + 1;
    _authFailStreak[pluginId] = streak;
    if (streak >= _authBanThreshold) {
      final ttl = _banTtlFor(streak);
      _authBannedUntil[pluginId] = DateTime.now().add(ttl);
      AppLog.warn('plugin',
          '[$pluginId] 鉴权连续失败 $streak 次，熔断 ${_banWaitLabel(_authBannedUntil[pluginId]!)}: $msg');
    }
  }

  // 三端统一鉴权失效关键词（与桌面端 AUTH_FAIL_RE / isAuthError 一致）。
  // 数据源：Core error_patterns auth_fail（失败回退内置），其余判定分支不变。
  static const List<String> _builtinAuthFailPatterns = [
    r'API密钥',
    r'API\s*key',
    r'api[_\s-]?secret',
    r'卡密',
    r'\b40[13]\b',
    r'鉴权失效已临时熔断',
  ];

  static bool isAuthFailureMessage(String msg) => _matchesAnyPattern(
      msg, _errorPatternsWithFallback('auth_fail', _builtinAuthFailPatterns));

  // ==================== 确定性失败负缓存（与移动端一致） ====================
  // 能力型报错（不支持平台/音质）：与鉴权无关
  static const List<String> _builtinCapabilityPatterns = [
    r'不支持该平台',
    r'不支持.{0,8}音质',
    r'音质.{0,8}不支持',
    r'无此音质',
    r'未开放平台',
  ];

  static bool isCapabilityFailureMessage(String msg) => _matchesAnyPattern(
      msg, _errorPatternsWithFallback('capability', _builtinCapabilityPatterns));

  // 平台级能力缺失（该平台所有档位都不可用）
  static const List<String> _builtinPlatformBannedPatterns = [
    r'不支持该平台',
    r'未开放平台',
  ];

  static bool _isPlatformUnsupportedMessage(String msg) => _matchesAnyPattern(
      msg,
      _errorPatternsWithFallback(
          'platform_banned', _builtinPlatformBannedPatterns));

  // 封 IP / 插件实例缺失等重试注定同样失败的错误：按插件记 60s 冷却，
  // 任一成功响应即解除。此前每首歌会按音质阶梯 × 兜底插件逐级重打数百次。
  static final Map<String, DateTime> _deterministicBannedUntil = {};
  static const Duration _deterministicBanTtl = deterministicBanTtl;

  // 平台/平台+档位级能力缺失：卡密不支持 kw 只禁 kw，档位不支持只禁该档位组合
  static final Map<String, DateTime> _capabilityBannedUntil = {};
  static const Duration _capabilityBanTtl = capabilityBanTtl;

  static const List<String> _builtinDeterministicFailurePatterns = [
    r'block\s*ip',
    r'插件实例不存在',
  ];

  // 档位级音质缺失兜底（原 :914 内联式，单列对齐 Watch 分级用法）
  static const List<String> _builtinQualityBannedPatterns = [r'无此音质'];

  static bool _isDeterministicFailureMessage(String msg) => _matchesAnyPattern(
      msg,
      _errorPatternsWithFallback(
          'deterministic_failure', _builtinDeterministicFailurePatterns));

  static bool _isDeterministicBanned(String pluginId) {
    final until = _deterministicBannedUntil[pluginId];
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _deterministicBannedUntil.remove(pluginId);
      return false;
    }
    return true;
  }

  static void _markDeterministicFailure(String pluginId, String msg) {
    if (!_isDeterministicFailureMessage(msg)) return;
    if (_isDeterministicBanned(pluginId)) return;
    _deterministicBannedUntil[pluginId] =
        DateTime.now().add(_deterministicBanTtl);
    final brief = msg.length > 40 ? '${msg.substring(0, 40)}…' : msg;
    AppLog.warn('plugin',
        '[$pluginId] 确定性失败（$brief），${_deterministicBanTtl.inSeconds} 秒内跳过该插件');
  }

  static void _clearDeterministicBan(String pluginId) {
    _deterministicBannedUntil.remove(pluginId);
  }

  static bool _isCapabilityBanned(
      String pluginId, String platform, String quality) {
    final now = DateTime.now();
    _capabilityBannedUntil.removeWhere((_, until) => now.isAfter(until));
    if (_capabilityBannedUntil.containsKey('$pluginId|$platform')) return true;
    if (quality.isNotEmpty &&
        _capabilityBannedUntil
            .containsKey('$pluginId|$platform|$quality')) {
      return true;
    }
    return false;
  }

  static void _markCapabilityFailure(
      String pluginId, String platform, String quality, String msg) {
    if (platform.isEmpty) return;
    // 平台级优先判定：卡密类报错常写「不支持该平台或音质」，两者都能匹配，
    // 按平台级处理（该平台全部档位短路），档位级仅兜纯音质报错。
    // 档位级兜底数据源：Core quality_banned（失败回退内置「无此音质」）
    final key = _isPlatformUnsupportedMessage(msg)
        ? '$pluginId|$platform'
        : (quality.isNotEmpty &&
                (isUnsupportedQualityError(msg) ||
                    _matchesAnyPattern(
                        msg,
                        _errorPatternsWithFallback('quality_banned',
                            _builtinQualityBannedPatterns))))
            ? '$pluginId|$platform|$quality'
            : '';
    if (key.isEmpty || _capabilityBannedUntil.containsKey(key)) return;
    _capabilityBannedUntil[key] = DateTime.now().add(_capabilityBanTtl);
    final brief = msg.length > 40 ? '${msg.substring(0, 40)}…' : msg;
    AppLog.warn('plugin',
        '[$pluginId] 能力缺失（$brief），${_capabilityBanTtl.inSeconds} 秒内跳过同平台/档位请求');
  }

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
      if (isAuthFailureMessage(msg)) rethrow;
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
      final url = (obj['url'] ?? obj['link'] ?? obj['playUrl']) as String?;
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
        final ekey = obj['ekey'] as String?;
        final cek = obj['cek'] as String?;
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
      url = (obj['url'] ?? obj['link'] ?? obj['playUrl']) as String?;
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

  Future<String> _lxCacheSongId(Map<String, dynamic> songInfo, String quality) async {
    // core 单点（plugins::resolve_plan，三端同口径）；native 不可用回退 Dart 内置
    try {
      return await frb.pluginLxCacheSongId(
          songInfoJson: jsonEncode(songInfo), quality: quality);
    } catch (_) {}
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

  // ==================== kg 分档 hash（对齐桌面端 lxUrlResolver.withKgQualityHash） ====================

  String _kgHashField(Map<String, dynamic> songInfo, String field) {
    final v = songInfo[field];
    return v is String ? v.trim() : '';
  }

  /// kg 源按请求档位改写 hash：core 单点（plugins::resolve_plan），
  /// native 不可用回退 Dart 内置实现。
  Future<Map<String, dynamic>> _kgQualityHashSongInfo(
      Map<String, dynamic> songInfo, String quality) async {
    try {
      final out = await frb.pluginKgQualityHashSongInfo(
          songInfoJson: jsonEncode(songInfo), quality: quality);
      final decoded = jsonDecode(out);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return _kgQualityHashSongInfoDart(songInfo, quality);
  }

  /// Dart 内置兜底实现（对齐桌面端 lxUrlResolver.withKgQualityHash）
  Map<String, dynamic> _kgQualityHashSongInfoDart(
      Map<String, dynamic> songInfo, String quality) {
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
          if (selected.isEmpty) selected = _kgHashField(songInfo, 'origin_hash');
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

  Future<Map<String, dynamic>?> resolveLxUrl(
    Map<String, dynamic> songInfo,
    String quality,
  ) async {
    final source = songInfo['source']?.toString() ?? '';
    // kg 源按请求档位改写 hash（扩展档走 ResFileHash 等，不再共用默认 hash）
    final effectiveSongInfo = source == 'kg'
        ? await _kgQualityHashSongInfo(songInfo, quality)
        : songInfo;
    final songId = await _lxCacheSongId(effectiveSongInfo, quality);
    if (source.isEmpty || songId.isEmpty) return null;
    final cacheKey = '$source/$songId/$quality';

    final cached = _lxUrlCache[cacheKey];
    if (cached != null) {
      if (cached.expiresAt.isAfter(DateTime.now())) {
        return {
          'type': cached.type,
          'url': cached.url,
          'headers': cached.headers,
        };
      }
      _lxUrlCache.remove(cacheKey);
    }

    final inflight = _lxUrlInflight[cacheKey];
    if (inflight != null) return inflight;

    final task = _resolveLxUrlInner(effectiveSongInfo, source, quality, cacheKey);
    _lxUrlInflight[cacheKey] = task;
    try {
      return await task;
    } finally {
      if (identical(_lxUrlInflight[cacheKey], task)) {
        _lxUrlInflight.remove(cacheKey);
      }
    }
  }

  Future<Map<String, dynamic>?> _resolveLxUrlInner(
    Map<String, dynamic> songInfo,
    String source,
    String quality,
    String cacheKey,
  ) async {
    final sources = await store.loadSources();
    final lxPlugins = sources
        .where((p) => p.enabled && p.format == PluginFormat.lx)
        .toList();
    if (lxPlugins.isEmpty) return null;
    // 候选计划 core 单点（plugins::resolve_plan，三端同口径）：声明支持
    // 该音源的插件优先，无声明放弃（lx 协议 musicUrl 的 source 必须是插件
    // 声明支持的平台，盲试只会收获「未开放平台」错误）。native 不可用回退
    // 旧的 preferred/fallback 排序。
    List<PluginSource> candidates;
    try {
      final planJson = await frb.pluginPlanMusicUrlResolve(
        pluginsJson: jsonEncode(lxPlugins
            .map((p) => {
                  'id': p.id,
                  'name': p.name,
                  'format': p.format.name,
                  'enabled': p.enabled,
                  'sources': p.sources,
                })
            .toList()),
        source: source,
      );
      final ids = (jsonDecode(planJson) as List)
          .map((e) => e is Map ? e['pluginId']?.toString() ?? '' : '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      candidates = ids
          .map((id) => lxPlugins.where((p) => p.id == id).firstOrNull)
          .whereType<PluginSource>()
          .toList();
    } catch (_) {
      final preferred =
          lxPlugins.where((p) => p.sources.contains(source)).toList();
      final fallback =
          lxPlugins.where((p) => !p.sources.contains(source)).toList();
      candidates = [...preferred, if (preferred.isEmpty) ...fallback];
    }
    for (final plugin in candidates) {
      final result = await getMusicUrl(plugin, source, songInfo, quality);
      final url = result?['url'] as String?;
      if (result == null || url == null || url.isEmpty) continue;
      if (_lxUrlCache.length >= 500) {
        final now = DateTime.now();
        _lxUrlCache.removeWhere((_, e) => e.expiresAt.isBefore(now));
        while (_lxUrlCache.length >= 500) {
          _lxUrlCache.remove(_lxUrlCache.keys.first);
        }
      }
      _lxUrlCache[cacheKey] = (
        url: url,
        type: (result['type'] as String?) ?? quality,
        headers: result['headers'] as Map<String, String>?,
        expiresAt: DateTime.now().add(_lxUrlCacheTtl),
      );
      return result;
    }
    return null;
  }

  Future<Map<String, dynamic>?> getLyric(
    PluginSource source,
    String sourceKey,
    Map<String, dynamic> songInfo,
  ) async {
    if (source.format.usesMfSandbox) {
      return getMusicFreeLyric(source, songInfo);
    }
    final response = await lxRequest(source, 'lyric', {
      'source': sourceKey,
      'musicInfo': songInfo,
    }, timeoutMs: _lyricTimeout);
    return _normalizeLyricResponse(response);
  }

  Future<Map<String, dynamic>?> getMusicFreeLyric(
    PluginSource source,
    Map<String, dynamic> songInfo,
  ) async {
    await ensureLoaded(source);
    if (songInfo.isEmpty) return null;
    final raw = songInfo['rawData'];
    final musicItem = raw is Map<String, dynamic>
        ? Map<String, dynamic>.from(raw)
        : Map<String, dynamic>.from(songInfo);
    if (musicItem['platform'] == null) {
      musicItem['platform'] = source.name;
    }
    if (!musicItem.containsKey('title') && songInfo.containsKey('name')) {
      musicItem['title'] = songInfo['name'];
    }
    if (!musicItem.containsKey('artist') && songInfo.containsKey('singer')) {
      musicItem['artist'] = songInfo['singer'];
    }
    if (!musicItem.containsKey('id') && songInfo.containsKey('songmid')) {
      musicItem['id'] = songInfo['songmid'];
    }
    try {
      final response = await call(source.id, 'getLyric', [
        musicItem,
      ], timeoutMs: _lyricTimeout);
      return await _normalizeLyricResponse(response);
    } catch (e) {
      AppLog.warn('plugin', '获取歌词失败: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> _normalizeLyricResponse(dynamic response) async {
    if (response == null) return null;
    if (response is String) {
      final text = response.trim();
      return text.isEmpty
          ? null
          : {
              'lyric': text,
              'tlyric': null,
              'rlyric': null,
              'lxlyric': null,
              'yrc': null,
              'qrc': null,
              'eslrc': null,
            };
    }
    if (response is! Map) return null;
    final obj = response.cast<String, dynamic>();
    final mainRaw = _pickString([obj['lyric'], obj['rawLrc'], obj['lrc']]);
    // Baka 系 crypt:1 返回未解密 QRC/e-lrc hex 密文（主文/译文/罗马音同批
    // 加密）——调后端 qrc_decrypt 解密复用（三端同一能力）；失败置空走无歌词
    final encrypted = pluginLyricLooksEncrypted(mainRaw);
    var lyric = encrypted ? '' : mainRaw;
    var tlyric = _pickString([
      obj['tlyric'],
      obj['translation'],
      obj['translateLyric'],
    ]);
    var rlyric = _pickString([obj['rlyric'], obj['romanization']]);
    final lxlyric = _pickString([obj['lxlyric']]);
    final yrc = _pickString([obj['yrc']]);
    var qrc = _pickString([obj['qrc']]);
    final eslrc = _pickString([
      obj['eslrc'],
      obj['enhancedLrc'],
      obj['enh_lrc'],
    ]);
    if (encrypted) {
      final decrypted = await decryptPluginLyricText(mainRaw);
      if (decrypted != null && decrypted.trim().isNotEmpty) {
        qrc = decrypted;
        if (tlyric.isNotEmpty && pluginLyricLooksEncrypted(tlyric)) {
          tlyric = await decryptPluginLyricText(tlyric) ?? '';
        }
        if (rlyric.isNotEmpty && pluginLyricLooksEncrypted(rlyric)) {
          rlyric = await decryptPluginLyricText(rlyric) ?? '';
        }
      } else {
        tlyric = '';
        rlyric = '';
      }
    }
    if (lyric.isEmpty &&
        lxlyric.isEmpty &&
        yrc.isEmpty &&
        qrc.isEmpty &&
        eslrc.isEmpty) {
      return null;
    }
    return {
      'lyric': lyric,
      'tlyric': tlyric.isEmpty ? null : tlyric,
      'rlyric': rlyric.isEmpty ? null : rlyric,
      'lxlyric': lxlyric.isEmpty ? null : lxlyric,
      'yrc': yrc.isEmpty ? null : yrc,
      'qrc': qrc.isEmpty ? null : qrc,
      'eslrc': eslrc.isEmpty ? null : eslrc,
    };
  }

  Future<String?> getPic(
    PluginSource source,
    String sourceKey,
    Map<String, dynamic> songInfo,
  ) async {
    final response = await lxRequest(source, 'pic', {
      'source': sourceKey,
      'musicInfo': songInfo,
    });
    if (response is! String ||
        response.isEmpty ||
        response.length > 2048 ||
        !RegExp(r'^https?:').hasMatch(response)) {
      return null;
    }
    return response;
  }

  // ==================== 搜索 ====================

  Future<List<PluginSearchResult>> searchInPlugin(
    PluginSource source,
    String sourceKey,
    String keyword, {
    int limit = 30,
  }) async {
    return lxHostSearchFallback(source, sourceKey, keyword, limit: limit);
  }

  // ==================== 生命周期 ====================

  Future<void> destroy(String pluginId) async {
    final id = _resolveId(pluginId);
    _ready.remove(id);
    _metadata.remove(id);
    _aliases.removeWhere((k, v) => k == pluginId || v == id);
    try {
      await frb.pluginEngineDestroy(dataDir: dataDir, pluginId: id);
    } catch (e) {
      AppLog.debug('plugin', '销毁插件实例 $id 失败: $e');
    }
  }

  Future<void> destroyAll() async {
    _ready.clear();
    _metadata.clear();
    _aliases.clear();
    try {
      await frb.pluginEngineDestroyAll(dataDir: dataDir);
    } catch (e) {
      AppLog.debug('plugin', '销毁全部插件实例失败: $e');
    }
  }

  // ==================== 工具 ====================

  void _emitLogs(List<EngineLog> logs) {
    for (final entry in logs) {
      switch (entry.level) {
        case 'error':
          AppLog.error('plugin', '[plugin:js] ${entry.message}');
        case 'warn':
          AppLog.warn('plugin', '[plugin:js] ${entry.message}');
        default:
          AppLog.debug('plugin', '[plugin:js] ${entry.message}');
      }
    }
  }

  List<dynamic> _toCloneableArgs(List<dynamic> args) {
    return args.map((arg) {
      if (arg == null) return arg;
      if (arg is String || arg is num || arg is bool) return arg;
      try {
        return jsonDecode(jsonEncode(arg));
      } catch (_) {
        // 解析兜底：不可序列化参数按 null 传递
        return null;
      }
    }).toList();
  }

  String _pickString(List<dynamic> values) {
    for (final v in values) {
      if (v is String && v.isNotEmpty) return v;
    }
    return '';
  }
}

/// 是否为未解密的加密歌词密文（与移动端 pluginLyricLooksEncrypted 判据一致）：
/// Baka 系插件 crypt:1 时返回 QRC/e-lrc 的 3DES+zlib 包 hex 密文，不能当歌词
/// 展示。判据：剥空白后几乎全为十六进制字符且无 [mm:ss 时间戳——真实歌词
/// （LRC/QRC/YRC/lys）必然带时间戳。
bool pluginLyricLooksEncrypted(String text) {
  final t = text.replaceAll(RegExp(r'\s'), '');
  if (t.length < 48) return false;
  final nonHex = t.replaceAll(RegExp(r'[0-9A-Fa-f]'), '').length;
  return nonHex <= t.length * 0.05 &&
      !RegExp(r'\[\d{1,3}:\d{2}').hasMatch(text);
}

/// 解密插件密文歌词（QQ QRC / 酷我 e-lrc，3DES+zlib hex）——调后端
/// decrypt_plugin_lyric（三端同一 Rust 实现，与原生歌词源内部解密同款）。
/// 失败/空结果返回 null。
Future<String?> decryptPluginLyricText(String hex) async {
  try {
    final out = await frb.decryptPluginLyric(
        encryptedHex: hex.replaceAll(RegExp(r'\s'), ''));
    final s = out.trim();
    return s.isEmpty ? null : s;
  } catch (e) {
    AppLog.debug('plugin', '解密插件歌词失败: $e');
    return null;
  }
}

class PluginEngineException implements Exception {
  final String message;
  PluginEngineException(this.message);

  @override
  String toString() => message;
}

class LxSongLevelError extends PluginEngineException {
  LxSongLevelError(super.message);
}

bool isSongLevelError(String message) {
  // 服务端下发规则优先（plugin_format_rules.songLevelErrorPatterns），内置留 fallback
  const builtinPatterns = [
    r'歌曲不存在',
    r'歌曲已下架',
    r'已?下架',
    r'版权.{0,4}(限制|保护|原因)',
    r'需要?登录',
    r'地区限制',
    r'需要?\s*(VIP|会员|付费)',
    r'VIP歌曲',
    r'会员歌曲',
    r'付费歌曲',
    r'无版权',
    r'暂无版权',
  ];
  final rules = PluginEngine._formatRules?['songLevelErrorPatterns'];
  final patterns = <String>[];
  if (rules is List && rules.isNotEmpty) {
    for (final entry in rules) {
      if (entry is Map) {
        final p = entry['pattern']?.toString() ?? '';
        if (p.isNotEmpty) patterns.add(p);
      }
    }
  }
  final effective = patterns.isNotEmpty ? patterns : builtinPatterns;
  for (final pattern in effective) {
    if (RegExp(pattern, caseSensitive: false).hasMatch(message)) return true;
  }
  return false;
}

/// 音质不支持判定：Core error_patterns quality_unsupported 优先（失败回退
/// 内置式，两份逐字一致），匹配逻辑与原内联 RegExp 等价。
const List<String> builtinQualityUnsupportedPatterns = [
  r'不支持.*音质',
  r'音质.*不支持',
  r'quality.*not\s+support',
  r'not\s+support.*quality',
];

bool isUnsupportedQualityError(String message) {
  final patterns = PluginEngine._errorPatternsWithFallback(
      'quality_unsupported', builtinQualityUnsupportedPatterns);
  for (final pattern in patterns) {
    if (RegExp(pattern, caseSensitive: false).hasMatch(message)) return true;
  }
  return false;
}
