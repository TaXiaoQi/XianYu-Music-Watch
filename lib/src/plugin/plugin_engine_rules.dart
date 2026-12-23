part of 'plugin_engine.dart';

/// 插件格式规则与错误正则缓存（按服务端/Core 下发，失败回退内置）。
class _PluginFormatRules {
  static Map<String, dynamic>? _formatRules;
  static String? _formatRulesVersion;
  static DateTime _formatRulesAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _formatRulesTtl = Duration(hours: 6);

  static String? get formatRulesVersion => _formatRulesVersion;

  /// 拉取服务端格式判定规则（带 TTL + rulesVersion 缓存）。
  /// 失败静默：isLx/isBakaV2 判定回退内置规则。
  static Future<void> ensureFormatRules({bool force = false}) async {
    final invoker = PluginEngine.serverActionProvider;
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

  // ====== 插件错误识别正则（Core error_patterns 三端单点） ======

  /// Core plugins::error_patterns 常量缓存（引擎创建后首次调用时拉取一次）。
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
        // 兜底：native 库未加载，回退内置 Dart 正则表
        _coreErrorPatternsCache = null;
      }
    }
    return _coreErrorPatternsCache?[kind];
  }

  /// 预热 Core 错误正则缓存（引擎创建时调用一次）。
  static void ensureErrorPatterns() {
    _coreErrorPatterns('quality_unsupported');
  }
}

final PluginEngineCircuit pluginEngineCircuit = PluginEngineCircuit(
  patternProvider: _PluginFormatRules._coreErrorPatterns,
);

final PluginEngineCircuit _watchCircuit = pluginEngineCircuit;

/// 插件失败策略：鉴权熔断、能力缺失与确定性失败负缓存。
/// 实现统一收敛在共享包 PluginEngineCircuit，本类保留原有静态调用面。
class _PluginAuthCircuit {
  static const int authBanThreshold = pluginFailureAuthBanThreshold;
  static const Duration authBanTtlBase = pluginFailureAuthBanTtlBase;
  static const Duration authBanTtlMax = pluginFailureAuthBanTtlMax;
  static const Duration deterministicBanTtl = pluginFailureDeterministicBanTtl;
  static const Duration capabilityBanTtl = pluginFailureCapabilityBanTtl;

  static final Map<String, DateTime> _authBannedUntil =
      _watchCircuit.authBannedUntil;
  static final Map<String, int> _authFailStreak = _watchCircuit.authFailStreak;

  static Duration banTtlForTest(int streak) =>
      pluginFailureAuthBanTtlForStreak(streak);

  static String _banWaitLabel(DateTime until) =>
      _watchCircuit.banWaitLabel(until);

  static bool isAuthBanned(String pluginId) =>
      _watchCircuit.isAuthBanned(pluginId);

  static void _markAuthFailure(String pluginId, String msg) =>
      _watchCircuit.markAuthFailure(pluginId, msg);

  static bool isAuthFailureMessage(String msg) =>
      _watchCircuit.isAuthFailureMessage(msg);

  static bool isCapabilityFailureMessage(String msg) =>
      _watchCircuit.isCapabilityFailureMessage(msg);
}
