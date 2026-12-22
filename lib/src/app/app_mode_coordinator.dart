import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_mode.dart';
import '../core/application_logger.dart';
import '../core/keep_alive.dart';
import '../core/rust_init.dart';
import '../link/link_provider.dart';
import '../player/listen_stats.dart';
import '../player/player_provider.dart' show audioHandler;
import '../player/watch_audio_service.dart';
import '../plugin/fallback_modules/sync.dart';

/// 应用模式编排器（composition root 层）：把 AppMode 状态变更映射为
/// 联动通道/保活/播放器/后端兜底同步等跨领域副作用。
///
/// core/app_mode.dart 只保留状态与持久化，不再反向依赖 domain 层。
class AppModeCoordinator {
  AppModeCoordinator(this._ref) {
    _ref.listen<String>(appModeProvider, (prev, next) {
      if (prev == null || prev == next) return;
      unawaited(_applyMode(next));
    });
    _watchRustForFallback();
  }

  final Ref _ref;
  bool _rustFallbackWatched = false;

  /// 独立模式启动/切换后：Rust 就绪时挂载兜底模块同步（幂等）。
  void _watchRustForFallback() {
    if (_rustFallbackWatched) return;
    if (_ref.read(appModeProvider) != appModeStandalone) return;
    _rustFallbackWatched = true;
    _ref.listen<AsyncValue<void>>(rustInitProvider, (prev, next) {
      if (next.hasValue) initFallbackModuleSyncFromRef(_ref);
    }, fireImmediately: true);
  }

  Future<void> _applyMode(String mode) async {
    if (mode == appModeStandalone) {
      // 独立模式停用联动通道：断开当前链路并停止自动重连/回探（省电、避免误连）
      unawaited(_ref.read(linkControllerProvider.notifier).deactivate());
      unawaited(LinkKeepAlive.stop());
      _watchRustForFallback();
      _ref
        ..read(rustInitProvider)
        ..read(listenStatsProvider);
      unawaited(initWatchAudioService());
    } else {
      unawaited(LinkKeepAlive.start());
      // 切入联动模式：按需绑定通道并按配对/开关自动连接
      unawaited(_ref.read(linkControllerProvider.notifier).init());
      try {
        await audioHandler?.pause();
      } catch (e) {
        AppLog.warn('player', '暂停播放器失败: $e');
      }
    }
  }
}

/// 在 app 壳层初始化时读取一次即可挂载模式编排监听。
final appModeCoordinatorProvider = Provider<AppModeCoordinator>(
  AppModeCoordinator.new,
);
