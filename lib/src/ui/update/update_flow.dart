import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/auth_provider.dart';
import '../../i18n/i18n.dart';
import '../../update/app_update.dart';
import '../common/full_dialog.dart';
import '../common/theme_colors.dart';
import '../common/watch_fit.dart';
import '../common/watch_toast.dart';

/// 版本更新/内测门禁 UI 流程（展示层编排；纯版本比较在 update/app_update.dart）。

Future<LatestVersion?> fetchWatchLatest(WidgetRef ref) =>
    ref.read(authProvider.notifier).fetchServerUpdate();

Future<void> showUpdatePage(
  BuildContext context,
  LatestVersion latest, {
  VoidCallback? onUpdate,
}) {
  return showFullDialog<void>(
    context: context,
    builder: (ctx) {
      final s = ctx.watchScale();
      return FullDialogScaffold(
        title: tr('发现新版本'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'v${latest.version}',
                  style: TextStyle(
                    fontSize: 16 * s,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
                _badge(ctx, tr('腕上版')),
              ],
            ),
            SizedBox(height: 10 * s),
            if (latest.content.isNotEmpty)
              Text(
                latest.content,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12 * s,
                  height: 1.55,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              )
            else
              Text(
                tr('更新内容暂无说明'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12 * s,
                  color: Colors.white.withValues(alpha: 0.45),
                ),
              ),
          ],
        ),
        actions: [
          FullDialogButton(
            label: tr('暂不更新'),
            onPressed: () => Navigator.pop(ctx),
          ),
          FullDialogButton(
            label: tr('去更新'),
            primary: true,
            onPressed: () {
              Navigator.pop(ctx);
              onUpdate?.call();
            },
          ),
        ],
      );
    },
  );
}

Widget _badge(BuildContext context, String text) {
  final s = context.watchScale();
  return Container(
    padding: EdgeInsets.symmetric(horizontal: 6 * s, vertical: 2 * s),
    decoration: BoxDecoration(
      color: kAccent.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 9 * s,
        color: kAccent,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

void toastUpdateOnPhone(BuildContext context) {
  showWatchToast(context, tr('请在手机端下载最新版腕上应用'));
}

Future<bool> maybeGateBetaAccess(WidgetRef ref, BuildContext context) async {
  if (!kReleaseMode) return false;
  if (!isBetaBuild) return false;
  while (true) {
    final access = await ref.read(authProvider.notifier).verifyBetaAccess();
    if (!context.mounted) return false;
    if (access != null) {
      final (bool allowed, bool pending) = access;
      if (allowed) return false;
      await showBetaGatePage(context, pending: pending);
      return true;
    }
    final retry = await showBetaUnverifiedPage(context);
    if (!retry) return true;
  }
}

/// 无法验证内测资格整页弹窗。返回 true 表示选择重试（「退出软件」直接结束应用）。
Future<bool> showBetaUnverifiedPage(BuildContext context) async {
  final retry = await showFullDialog<bool>(
    context: context,
    builder: (ctx) {
      final s = ctx.watchScale();
      return PopScope(
        canPop: false,
        child: FullDialogScaffold(
          title: tr('无法验证内测资格'),
          content: Text(
            tr('请连接网络后重试。若持续失败，请联系管理员。'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12 * s,
              height: 1.55,
              color: Colors.white.withValues(alpha: 0.72),
            ),
          ),
          actions: [
            FullDialogButton(label: tr('退出软件'), onPressed: SystemNavigator.pop),
            FullDialogButton(
              label: tr('重试'),
              primary: true,
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      );
    },
  );
  return retry ?? false;
}

/// 未获内测资格整页弹窗（腕上端无申请入口，提示在手机端申请）。
Future<void> showBetaGatePage(BuildContext context, {required bool pending}) {
  return showFullDialog<void>(
    context: context,
    builder: (ctx) {
      final s = ctx.watchScale();
      return PopScope(
        canPop: false,
        child: FullDialogScaffold(
          title: tr('内测资格提示'),
          content: Text(
            pending
                ? tr('该设备的内测申请正在审核中，请耐心等待管理员审核，审核结果将以反馈回复通知。')
                : tr('当前设备未申请内测资格，无法使用内测版本。请在手机端打开弦予音乐提交内测申请。'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12 * s,
              height: 1.55,
              color: Colors.white.withValues(alpha: 0.72),
            ),
          ),
          actions: [
            FullDialogButton(label: tr('退出软件'), onPressed: SystemNavigator.pop),
          ],
        ),
      );
    },
  );
}
