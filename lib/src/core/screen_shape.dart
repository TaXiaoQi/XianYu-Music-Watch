import 'package:flutter/services.dart';

import 'application_logger.dart';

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
