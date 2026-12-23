import 'package:shared_preferences/shared_preferences.dart';
import 'package:xianyu_client_shared/app_update_version.dart';

import '../auth/auth_provider.dart';
import '../core/app_version.dart';

/// 更新检查/版本比较领域逻辑（纯逻辑 + 本地提示标记，不依赖 UI）。
const String kWatchUpdatePromptKey = 'watch_app_update_last_prompt_date';

int compareVersions(String a, String b) => compareAppVersions(a, b);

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
  final pre = parseAppVersion(kAppVersion).pre ?? '';
  return pre.toLowerCase().startsWith('beta');
}

/// 内测锁（fail-closed）：
/// - 联网验签通过且 allowed → 放行；
/// - allowed=false → 锁（审核中/未申请文案区分）；
/// - 无法验证（断网且无有效缓存 / 响应不可信）→ 锁，仅提供重试与退出。
/// 返回 true 表示已锁定（应终止后续启动检查）。
