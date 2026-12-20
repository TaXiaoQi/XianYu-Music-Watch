import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/i18n.dart';
import 'application_logger.dart';

extension WatchFitContext on BuildContext {
  double watchScale() {
    // 几乎所有页面/组件都通过 watchScale 取缩放系数：顺带建立语言作用域依赖，
    // 语言切换后当前可见页面原地重建，无需重建 MaterialApp（不清空导航栈）。
    I18nScope.of(this);
    return (MediaQuery.of(this).size.shortestSide / 200).clamp(0.85, 1.30);
  }
}

class WatchScreenShape {
  static const _ch = MethodChannel('xianyu/screen_shape');

  static bool isRound = true;

  static Future<void> probe() async {
    try {
      final r = await _ch.invokeMethod<bool>('isRound');
      if (r != null) isRound = r;
    } catch (e) {
      AppLog.debug('watch', '探测屏幕形状失败: $e');
    }
    if (!isRound) {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      if (views.isNotEmpty) {
        final s = views.first.physicalSize;
        if (s.width > 0 && s.height > 0 &&
            ((s.width / s.height) - 1).abs() < 0.08) {
          isRound = true;
        }
      }
    }
  }
}

extension WatchShapeContext on BuildContext {
  bool get isRoundWatch => WatchScreenShape.isRound;
}
