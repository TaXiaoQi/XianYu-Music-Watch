import 'package:flutter/services.dart';

import 'application_logger.dart';

class LinkKeepAlive {
  static const MethodChannel _channel = MethodChannel('xianyu/keep_alive');
  static bool _started = false;

  static Future<void> start() async {
    if (_started) return;
    // 先占位再 await：并发调用（启动 + 切换模式）不会重复下发原生 start
    _started = true;
    try {
      await _channel.invokeMethod('start');
    } catch (e) {
      _started = false;
      AppLog.warn('link', '启动后台保活失败: $e');
    }
  }
}
