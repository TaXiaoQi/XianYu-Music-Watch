import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/i18n.dart';
import 'application_logger.dart';

extension WatchFitContext on BuildContext {
  double watchScale() {
    // 几乎所有页面/组件都通过 watchScale 取缩放系数：顺带建立语言作用域依赖，
    // 语言切换后当前可见页面原地重建，无需重建 MaterialApp（不清空导航栈）。
    I18nScope.of(this);
    return (MediaQuery.sizeOf(this).shortestSide / 200).clamp(0.85, 1.30);
  }
}

/// 圆屏/方屏探测状态（原生通道，失败按非圆屏兜底）。
class WatchScreenShape {
  static const _ch = MethodChannel('xianyu/screen_shape');

  /// 圆/方屏判定结果。未知（通道不可用/返回空）时按非圆屏兜底：
  /// 宽高比接近 1 无法区分圆屏与方屏，不能再据此猜成圆屏。
  static bool isRound = false;

  static Future<void> probe() async {
    try {
      final r = await _ch.invokeMethod<bool>('isRound');
      if (r != null) {
        isRound = r;
        return;
      }
      AppLog.debug('watch', '屏幕形状通道返回空，按非圆屏兜底');
    } catch (e) {
      AppLog.debug('watch', '探测屏幕形状失败，按非圆屏兜底: $e');
    }
    isRound = false;
  }
}

extension WatchShapeContext on BuildContext {
  bool get isRoundWatch => WatchScreenShape.isRound;
}
