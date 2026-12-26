import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/client_hooks.dart';
import 'package:xianyu_client_shared/online_quality_probe.dart' as shared_probe;
import 'package:xianyu_client_shared/plugin_catalog_core.dart'
    show PluginCatalogCoreHooks, configurePluginCatalogCoreHooks;

import 'app.dart';
import 'src/core/app_mode.dart';
import 'src/core/application_logger.dart';
import 'src/core/rust_init.dart';
import 'src/core/screen_shape.dart';
import 'src/i18n/i18n.dart';
import 'src/player/listen_stats.dart';
import 'src/player/online_quality_probe.dart' show kQualityLadder;
import 'src/player/watch_audio_service.dart';
import 'src/rust/api.dart' as rust;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  bindSharedClientHooks(
    translate: tr,
    debug: AppLog.debug,
    info: AppLog.info,
    warn: AppLog.warn,
    error: AppLog.error,
  );
  configurePluginCatalogCoreHooks(
    PluginCatalogCoreHooks(
      encryptNeteasePicId: (picId) => rust.encryptNeteasePicId(picId: picId),
      normalizeKuwoCoverUrl: (url) => rust.normalizeKuwoCoverUrl(url: url),
      getLxCover: (songInfoJson) => rust.getLxCover(songInfoJson: songInfoJson),
    ),
  );
  shared_probe.configureOnlineQualityLadderProvider(() => kQualityLadder);
  // 屏幕形状 MethodChannel 与本地 SharedPreferences 读取互不依赖，
  // 冷启动并行执行，首帧前少串行等待一次平台通道往返。
  final startup = await Future.wait<Object?>([
    WatchScreenShape.probe().then<Object?>((_) => null),
    readAppMode(),
  ]);
  final appMode = startup[1] as String;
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
