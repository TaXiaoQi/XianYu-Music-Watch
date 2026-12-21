import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../link/link_provider.dart';
import '../player/listen_stats.dart';
import '../player/player_provider.dart' show audioHandler;
import '../player/watch_audio_service.dart';
import '../plugin/fallback_modules/sync.dart';
import 'application_logger.dart';
import 'keep_alive.dart';
import 'rust_init.dart';

const appModeKey = 'appMode';
const appModeLink = 'link';
const appModeStandalone = 'standalone';

Future<String> readAppMode() async {
  final prefs = await SharedPreferences.getInstance();
  return (prefs.getString(appModeKey) ?? appModeLink) == appModeStandalone
      ? appModeStandalone
      : appModeLink;
}

Future<void> writeAppMode(String mode) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(appModeKey, mode);
}

/// 联动/独立模式状态控制器（联动/独立、切换持久化与副作用）。
class AppModeNotifier extends Notifier<String> {
  static String _seeded = appModeLink;

  static void seed(String mode) => _seeded = mode;

  bool _rustFallbackWatched = false;

  @override
  String build() {
    // 独立模式启动：Rust 就绪后挂载兜底模块同步（联动启动时不触碰 Rust，
    // 待运行期切到独立模式时再由 _watchRustForFallback 挂载）
    if (_seeded == appModeStandalone) _watchRustForFallback();
    return _seeded;
  }

  /// 监听 Rust 初始化完成并挂载兜底模块同步（幂等，仅独立模式需要）
  void _watchRustForFallback() {
    if (_rustFallbackWatched) return;
    _rustFallbackWatched = true;
    ref.listen<AsyncValue<void>>(rustInitProvider, (prev, next) {
      if (next.hasValue) initFallbackModuleSyncFromRef(ref);
    }, fireImmediately: true);
  }

  bool get isLink => state == appModeLink;
  bool get isStandalone => state == appModeStandalone;

  Future<void> change(String mode) async {
    if (mode != appModeLink && mode != appModeStandalone) return;
    if (mode == state) return;
    state = mode;
    unawaited(writeAppMode(mode).catchError((_) {}));
    if (mode == appModeStandalone) {
      // 独立模式停用联动通道：断开当前链路并停止自动重连/回探（省电、避免误连）
      unawaited(ref.read(linkControllerProvider.notifier).deactivate());
      unawaited(LinkKeepAlive.stop());
      _watchRustForFallback();
      ref
        ..read(rustInitProvider)
        ..read(listenStatsProvider);
      unawaited(initWatchAudioService());
    } else {
      unawaited(LinkKeepAlive.start());
      // 切入联动模式：按需绑定通道并按配对/开关自动连接
      unawaited(ref.read(linkControllerProvider.notifier).init());
      try {
        await audioHandler?.pause();
      } catch (e) {
        AppLog.warn('player', '暂停播放器失败: $e');
      }
    }
  }
}

final appModeProvider = NotifierProvider<AppModeNotifier, String>(
  AppModeNotifier.new,
);
