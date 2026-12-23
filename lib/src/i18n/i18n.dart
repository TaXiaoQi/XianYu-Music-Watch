import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/widgets.dart'
    show BuildContext, InheritedNotifier, WidgetsBinding;
import 'package:xianyu_client_shared/i18n_engine.dart';

import '../rust/api.dart' as frb;
import 'en_dict_gen.dart';
import 'en_dict_manual.dart';
import 'en_dict_watch.dart';
import 'tw_dict.dart';

export 'package:xianyu_client_shared/i18n_engine.dart'
    show I18nEngine, I18nMode;

/// 将设置中的 `language` 值（system/zhCN/zhTW/en）解析为运行模式。
I18nMode i18nModeForLanguage(String lang) => switch (lang) {
  'zhCN' => I18nMode.zhCn,
  'zhTW' => I18nMode.zhTw,
  'en' => I18nMode.en,
  _ => i18nModeForSystemLocale(),
};

/// 跟随系统语言：zh-Hant / zh-TW / zh-HK / zh-MO 走繁体，其余中文走简体。
I18nMode i18nModeForSystemLocale() {
  final locales = WidgetsBinding.instance.platformDispatcher.locales;
  if (locales.isEmpty) return I18nMode.zhCn;
  final first = locales.first;
  switch (first.languageCode) {
    case 'en':
      return I18nMode.en;
    case 'zh':
      final cc = first.countryCode;
      if (first.scriptCode == 'Hant' ||
          cc == 'TW' ||
          cc == 'HK' ||
          cc == 'MO') {
        return I18nMode.zhTw;
      }
      return I18nMode.zhCn;
  }
  return I18nMode.zhCn;
}

/// 语言模式变更通知作用域：挂在 MaterialApp.builder 中包住全部路由。
/// 依赖它的组件在切换语言时原地重建，无需重建 MaterialApp/Navigator
/// （避免切语言把导航栈清空回首页）。
class I18nScope extends InheritedNotifier<ValueNotifier<int>> {
  const I18nScope({super.key, required super.notifier, required super.child});

  /// 读取并建立依赖；返回当前语言版本号（仅用于触发重建）。
  static int of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<I18nScope>()
          ?.notifier
          ?.value ??
      0;
}

class I18n {
  I18n._();

  static I18nMode get mode => _engine.mode;

  static set mode(I18nMode m) => _engine.setMode(m);

  static final ValueNotifier<int> modeVersion = _engine.modeVersion;

  // 延后到当前帧结束再通知：setMode 在 XianYuWatchApp.build 中被调用，
  // 若同步 notifyListeners 会触发依赖方在 build 期间 markNeedsBuild。
  static void setMode(I18nMode m) => _engine.setMode(m);
}

final Map<String, String> enDict = {
  ...enDictGen,
  ...enDictManual,
  ...enDictWatch,
};

final I18nEngine _engine = I18nEngine(
  enDict: enDict,
  twDict: twDict,
  deferModeNotify: true,
  coreConvert: frb.s2TConvert,
);

String tr(String source, [Map<String, Object>? args]) =>
    _engine.tr(source, args);

const List<String> _kExceptionPrefixes = [
  'Exception: ',
  'Bad state: ',
  'StateError: ',
  'FormatException: ',
  'Invalid argument(s): ',
  'AuthException: ',
  'CloudException: ',
  'PluginEngineException: ',
];

String _stripExceptionPrefix(String s) {
  var out = s;
  for (var i = 0; i < 3; i++) {
    var changed = false;
    for (final p in _kExceptionPrefixes) {
      if (out.startsWith(p)) {
        out = out.substring(p.length).trimLeft();
        changed = true;
        break;
      }
    }
    if (!changed) break;
  }
  return out;
}

/// 动态错误/提示文案本地化（主要服务英文模式）：
/// 1. 去掉 `Bad state: ` / `Exception: ` 等异常包装前缀；
/// 2. 精确词条命中；
/// 3. 按首个冒号拆分「前缀：详情 / 前缀: 详情」，命中 `前缀：{e}` 模板或前缀词条后递归翻译详情；
/// 4. 分号分隔的多项错误逐项翻译；
/// 5. 常见带参数错误（含数字/手机号/版本号等）按规则翻译；
/// 6. 均未命中时保留原文。
String localizeMessage(String raw) {
  if (raw.isEmpty) return raw;
  final stripped = _stripExceptionPrefix(raw);
  if (stripped != raw) return localizeMessage(stripped);
  if (I18n.mode != I18nMode.en) return tr(raw);
  final exact = enDict[raw];
  if (exact != null) return exact;

  // 找最早出现的冒号分隔符（优先 ': ' 而非 ':'），只按第一个拆一次
  var bestIdx = -1;
  var bestSep = '';
  for (final sep in const [': ', '：', ':']) {
    final i = raw.indexOf(sep);
    if (i > 0 && (bestIdx < 0 || i < bestIdx)) {
      bestIdx = i;
      bestSep = sep;
    }
  }
  if (bestIdx > 0) {
    final prefix = raw.substring(0, bestIdx).trim();
    final rest = raw.substring(bestIdx + bestSep.length).trim();
    if (prefix.isNotEmpty && rest.isNotEmpty) {
      final tpl =
          enDict['$prefix：{e}'] ??
          enDict['$prefix: {e}'] ??
          enDict['$prefix：{errors}'];
      if (tpl != null) {
        return tpl.replaceAll('{e}', localizeMessage(rest));
      }
      final tp = enDict[prefix];
      if (tp != null) {
        return '$tp: ${localizeMessage(rest)}';
      }
      final restLoc = localizeMessage(rest);
      if (restLoc != rest) return '$prefix: $restLoc';
    }
  }

  // 分号分隔的错误摘要
  if (raw.contains('；')) {
    final parts = raw
        .split('；')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.length > 1) {
      final loc = parts.map(localizeMessage).toList();
      var changed = false;
      for (var i = 0; i < parts.length; i++) {
        if (loc[i] != parts[i]) changed = true;
      }
      if (changed) return loc.join('; ');
    }
  }

  // 带参数错误模板（英文）
  final rules = <(RegExp, String Function(Match))>[
    (
      RegExp(r'^验证码将发送至\s*(.+)$'),
      (m) => 'Verification code will be sent to ${m[1]}',
    ),
    (
      RegExp(r'^操作过于频繁，请\s*(\d+)\s*秒后再试$'),
      (m) => 'Too many attempts. Try again in ${m[1]} s',
    ),
    (RegExp(r'^服务异常\((\d+)\)$'), (m) => 'Service error (${m[1]})'),
    (
      RegExp(r'^人机验证获取失败[:：]\s*(.*)$'),
      (m) {
        final r = m[1]!.trim();
        return r.isEmpty
            ? 'Failed to get captcha'
            : 'Failed to get captcha: $r';
      },
    ),
    (RegExp(r'^(.+?)\s*已更新到\s*(.+)$'), (m) => '${m[1]} updated to ${m[2]}'),
  ];
  for (final (re, build) in rules) {
    final m = re.firstMatch(raw);
    if (m != null) return build(m);
  }
  return raw;
}

/// 异常/错误对象转本地化文案（`localizeError(e)` 可直接放进 `{e}` 占位符）
String localizeError(Object? error) =>
    error == null ? '' : localizeMessage(error.toString());

String fmtCompact(num n) {
  if (n >= 100000000) {
    final v = (n / 100000000).toStringAsFixed(1);
    return I18n.mode == I18nMode.en ? '${_trimZero(v)}B' : '${_trimZero(v)}亿';
  }
  if (n >= 10000) {
    if (I18n.mode == I18nMode.en) {
      final k = n / 1000;
      return k >= 100 ? '${k.round()}K' : '${_trimZero(k.toStringAsFixed(1))}K';
    }
    return '${_trimZero((n / 10000).toStringAsFixed(1))}万';
  }
  return '$n';
}

String _trimZero(String s) =>
    s.endsWith('.0') ? s.substring(0, s.length - 2) : s;

String localizeLyricText(String text) => _engine.localizeLyricText(text);
