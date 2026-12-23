import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/client_hooks.dart';

import 'app.dart';
import 'src/core/app_mode.dart';
import 'src/core/application_logger.dart';
import 'src/core/rust_init.dart';
import 'src/core/screen_shape.dart';
import 'src/i18n/i18n.dart';
import 'src/player/listen_stats.dart';
import 'src/player/watch_audio_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  bindSharedClientHooks(
    translate: tr,
    debug: AppLog.debug,
    info: AppLog.info,
    warn: AppLog.warn,
    error: AppLog.error,
  );
  await WatchScreenShape.probe();
  final appMode = await readAppMode();
  final linkMode = appMode == appModeLink;
  AppModeNotifier.seed(appMode);
  final container = ProviderContainer();
  if (!linkMode) {
    // 兜底配置同步由 AppModeNotifier 在 Rust 就绪后统一挂载
    // （独立模式启动或运行期从联动切到独立均会触发）
    container
      ..read(rustInitProvider)
      ..read(listenStatsProvider);
    unawaited(initWatchAudioService());
  }
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const XianYuWatchApp(),
    ),
  );
}
