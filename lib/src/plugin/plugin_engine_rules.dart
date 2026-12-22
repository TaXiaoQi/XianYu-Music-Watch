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
        // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
        _coreErrorPatternsCache = null;
      }
    }
    return _coreErrorPatternsCache?[kind];
  }

  /// Core 常量优先，空/失败回退 fallback（内置 Dart 正则表）。
  static List<String> _errorPatternsWithFallback(
    String kind,
    List<String> fallback,
  ) => _coreErrorPatterns(kind) ?? fallback;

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
}

/// 插件失败策略：鉴权熔断、能力缺失与确定性失败负缓存。
class _PluginAuthCircuit {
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
      final waitLabel = _banWaitLabel(_authBannedUntil[pluginId]!);
      AppLog.warn('plugin', '[$pluginId] 鉴权连续失败 $streak 次，熔断 $waitLabel: $msg');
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

  static bool isAuthFailureMessage(String msg) =>
      _PluginFormatRules._matchesAnyPattern(
        msg,
        _PluginFormatRules._errorPatternsWithFallback(
          'auth_fail',
          _builtinAuthFailPatterns,
        ),
      );

  // ==================== 确定性失败负缓存（与移动端一致） ====================
  // 能力型报错（不支持平台/音质）：与鉴权无关
  static const List<String> _builtinCapabilityPatterns = [
    r'不支持该平台',
    r'不支持.{0,8}音质',
    r'音质.{0,8}不支持',
    r'无此音质',
    r'未开放平台',
  ];

  static bool isCapabilityFailureMessage(String msg) =>
      _PluginFormatRules._matchesAnyPattern(
        msg,
        _PluginFormatRules._errorPatternsWithFallback(
          'capability',
          _builtinCapabilityPatterns,
        ),
      );

  // 平台级能力缺失（该平台所有档位都不可用）
  static const List<String> _builtinPlatformBannedPatterns = [
    r'不支持该平台',
    r'未开放平台',
  ];

  static bool _isPlatformUnsupportedMessage(String msg) =>
      _PluginFormatRules._matchesAnyPattern(
        msg,
        _PluginFormatRules._errorPatternsWithFallback(
          'platform_banned',
          _builtinPlatformBannedPatterns,
        ),
      );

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

  static bool _isDeterministicFailureMessage(String msg) =>
      _PluginFormatRules._matchesAnyPattern(
        msg,
        _PluginFormatRules._errorPatternsWithFallback(
          'deterministic_failure',
          _builtinDeterministicFailurePatterns,
        ),
      );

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
    _deterministicBannedUntil[pluginId] = DateTime.now().add(
      _deterministicBanTtl,
    );
    final brief = msg.length > 40 ? '${msg.substring(0, 40)}…' : msg;
    AppLog.warn(
      'plugin',
      '[$pluginId] 确定性失败（$brief），${_deterministicBanTtl.inSeconds} 秒内跳过该插件',
    );
  }

  static void _clearDeterministicBan(String pluginId) {
    _deterministicBannedUntil.remove(pluginId);
  }

  static bool _isCapabilityBanned(
    String pluginId,
    String platform,
    String quality,
  ) {
    final now = DateTime.now();
    _capabilityBannedUntil.removeWhere((_, until) => now.isAfter(until));
    if (_capabilityBannedUntil.containsKey('$pluginId|$platform')) return true;
    if (quality.isNotEmpty &&
        _capabilityBannedUntil.containsKey('$pluginId|$platform|$quality')) {
      return true;
    }
    return false;
  }

  static void _markCapabilityFailure(
    String pluginId,
    String platform,
    String quality,
    String msg,
  ) {
    if (platform.isEmpty) return;
    // 平台级优先判定：卡密类报错常写「不支持该平台或音质」，两者都能匹配，
    // 按平台级处理（该平台全部档位短路），档位级仅兜纯音质报错。
    // 档位级兜底数据源：Core quality_banned（失败回退内置「无此音质」）
    final key = _isPlatformUnsupportedMessage(msg)
        ? '$pluginId|$platform'
        : (quality.isNotEmpty &&
              (isUnsupportedQualityError(msg) ||
                  _PluginFormatRules._matchesAnyPattern(
                    msg,
                    _PluginFormatRules._errorPatternsWithFallback(
                      'quality_banned',
                      _builtinQualityBannedPatterns,
                    ),
                  )))
        ? '$pluginId|$platform|$quality'
        : '';
    if (key.isEmpty || _capabilityBannedUntil.containsKey(key)) return;
    _capabilityBannedUntil[key] = DateTime.now().add(_capabilityBanTtl);
    final brief = msg.length > 40 ? '${msg.substring(0, 40)}…' : msg;
    AppLog.warn(
      'plugin',
      '[$pluginId] 能力缺失（$brief），${_capabilityBanTtl.inSeconds} 秒内跳过同平台/档位请求',
    );
  }
}
