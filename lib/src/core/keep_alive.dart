import 'package:flutter/services.dart';

import 'application_logger.dart';

/// 联动模式低占用常驻保活（原生前景服务/后台任务）开关。
///
/// 状态严格跟随原生结果：只有原生确认启动成功才标记 [_started]，切到独立模式
/// 或显式停止时通过 [stop] 通知原生释放前台服务/后台任务，避免退出联动后
/// 仍长期驻留通知与耗电。
class LinkKeepAlive {
  LinkKeepAlive._();

  static const MethodChannel _channel = MethodChannel('xianyu/keep_alive');
  static bool _started = false;
  static bool _starting = false;

  /// 启动保活；幂等。原生返回 false 或抛异常时复位，允许下次重试。
  static Future<void> start() async {
    if (_started || _starting) return;
    _starting = true;
    try {
      final ok = await _channel.invokeMethod<bool>('start');
      if (ok == false) {
        AppLog.warn('link', '原生保活启动被拒绝');
        return;
      }
      _started = true;
    } catch (e) {
      AppLog.warn('link', '启动后台保活失败: $e');
    } finally {
      _starting = false;
    }
  }

  /// 停止保活；幂等。原生清理失败不阻塞模式切换，但记录日志。
  static Future<void> stop() async {
    if (!_started) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (e) {
      AppLog.debug('link', '停止后台保活失败: $e');
    } finally {
      _started = false;
    }
  }
}
