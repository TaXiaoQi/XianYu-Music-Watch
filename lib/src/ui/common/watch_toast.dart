import 'package:flutter/material.dart';

/// 显示腕上端统一的轻提示。
///
/// 所有页面/同步流程共用同一入口，避免各处重复定义 `_toast` 并统一处理
/// `context` 已销毁或 `ScaffoldMessenger` 不存在的情况。
void showWatchToast(
  BuildContext context,
  String message, {
  Duration duration = const Duration(seconds: 2),
}) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.showSnackBar(SnackBar(content: Text(message), duration: duration));
}
