import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 全局导航 key：由 app 壳层（MaterialApp.navigatorKey）与 UI 宿主共享，
/// 供无 BuildContext 的业务层通过 [WatchUiFeedback] 发出轻提示。
final GlobalKey<NavigatorState> appNavKey = GlobalKey<NavigatorState>();

/// UI 反馈端口：业务/播放域只依赖此接口，不直接依赖 Flutter 页面或
/// `ui/common` 实现；默认实现通过全局 Navigator 查找 ScaffoldMessenger。
abstract interface class WatchUiFeedback {
  void showToast(
    String message, {
    Duration duration = const Duration(seconds: 2),
  });
}

class _NavigatorWatchUiFeedback implements WatchUiFeedback {
  const _NavigatorWatchUiFeedback();

  @override
  void showToast(
    String message, {
    Duration duration = const Duration(seconds: 2),
  }) {
    final ctx = appNavKey.currentState?.context;
    if (ctx == null || !ctx.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(ctx);
    if (messenger == null) return;
    messenger.showSnackBar(
      SnackBar(content: Text(message), duration: duration),
    );
  }
}

final uiFeedbackProvider = Provider<WatchUiFeedback>(
  (ref) => const _NavigatorWatchUiFeedback(),
);
