import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_provider.dart';
import '../core/app_version.dart';

/// 更新检查/版本比较领域逻辑（纯逻辑 + 本地提示标记，不依赖 UI）。
const String kWatchUpdatePromptKey = 'watch_app_update_last_prompt_date';

({List<int> fields, String? pre, int preNum}) _parseVersion(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return (fields: const <int>[], pre: null, preNum: 0);
  if (s[0] == 'v' || s[0] == 'V') s = s.substring(1);
  if (s.isEmpty) return (fields: const <int>[], pre: null, preNum: 0);
  final dash = s.indexOf('-');
  final main = dash >= 0 ? s.substring(0, dash) : s;
  final preStr = dash >= 0 ? s.substring(dash + 1) : null;
  final fields = main.split('.').map((p) => int.tryParse(p) ?? 0).toList();
  var preNum = 0;
  if (preStr != null) {
    final m = RegExp(r'(\d+)').firstMatch(preStr);
    preNum = m != null ? int.tryParse(m.group(1)!) ?? 0 : 0;
  }
  return (fields: fields, pre: preStr, preNum: preNum);
}

/// 语义化版本比较：a > b 返回 1，a < b 返回 -1，相等返回 0。
int compareVersions(String a, String b) {
  final sa = a.trim();
  final sb = b.trim();
  if (sa.isEmpty || sb.isEmpty) {
    return sa.isEmpty == sb.isEmpty ? 0 : (sa.isEmpty ? -1 : 1);
  }
  final pa = _parseVersion(sa);
  final pb = _parseVersion(sb);
  final len = pa.fields.length > pb.fields.length
      ? pa.fields.length
      : pb.fields.length;
  for (var i = 0; i < len; i++) {
    final av = i < pa.fields.length ? pa.fields[i] : 0;
    final bv = i < pb.fields.length ? pb.fields[i] : 0;
    if (av != bv) return av > bv ? 1 : -1;
  }
  final preA = pa.pre;
  final preB = pb.pre;
  if (preA == null && preB == null) return 0;
  if (preA == null) return 1;
  if (preB == null) return -1;
  final aToken = RegExp(r'^[a-zA-Z]*').firstMatch(preA)?.group(0) ?? '';
  final bToken = RegExp(r'^[a-zA-Z]*').firstMatch(preB)?.group(0) ?? '';
  if (aToken != bToken) return aToken.compareTo(bToken) > 0 ? 1 : -1;
  if (pa.preNum != pb.preNum) return pa.preNum > pb.preNum ? 1 : -1;
  if (preA != preB) return preA.compareTo(preB) > 0 ? 1 : -1;
  return 0;
}

bool hasNewVersion(LatestVersion latest) =>
    compareVersions(latest.version, kAppVersion) > 0;

String _today() {
  final now = DateTime.now();
  return '${now.year}-${now.month}-${now.day}';
}

/// 今天是否已弹过更新（避免每次进应用都打扰），并记录今天的弹出标记。
/// 返回 true 表示可以弹出更新页。
Future<bool> claimUpdatePrompt() async {
  final prefs = await SharedPreferences.getInstance();
  final today = _today();
  if (prefs.getString(kWatchUpdatePromptKey) == today) return false;
  await prefs.setString(kWatchUpdatePromptKey, today);
  return true;
}

/// 腕上整页更新弹窗：展示最新版本与更新内容。
/// 「去更新」因手表无法直接打开下载链接，提示用户在手机端处理。

bool get isBetaBuild {
  final pre = _parseVersion(kAppVersion).pre ?? '';
  return pre.toLowerCase().startsWith('beta');
}

/// 内测锁（fail-closed）：
/// - 联网验签通过且 allowed → 放行；
/// - allowed=false → 锁（审核中/未申请文案区分）；
/// - 无法验证（断网且无有效缓存 / 响应不可信）→ 锁，仅提供重试与退出。
/// 返回 true 表示已锁定（应终止后续启动检查）。
