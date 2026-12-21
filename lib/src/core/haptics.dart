import 'package:flutter/services.dart';
import 'application_logger.dart';

/// 跨平台触觉反馈封装（原生直振优先，失败回退系统反馈）。
class Haptics {
  Haptics._();

  static const MethodChannel _ch = MethodChannel('xianyu/haptics');

  static bool _native = true;

  static Future<void> tick() async {
    if (_native) {
      try {
        final ok = await _ch.invokeMethod<bool>('tick');
        if (ok == true) return;
        _native = false;
      } on MissingPluginException {
        _native = false;
      } catch (e) {
        _native = false;
        AppLog.debug('haptics', '原生触觉通道异常，回退系统反馈: $e');
      }
    }
    await HapticFeedback.selectionClick();
  }
}
