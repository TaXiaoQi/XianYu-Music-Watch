import 'dart:async';

import 'package:audio_service/audio_service.dart' as asrv;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../i18n/i18n.dart';
import 'player_provider.dart'
    show WatchAudioHandler, activePlayerNotifier, audioHandler;

bool _started = false;

/// 在初始化后台音频服务前先应用已持久化语言，避免通知渠道名在英文环境仍用中文。
Future<void> _applyPersistedLanguage() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final lang = prefs.getString('language') ?? 'system';
    I18n.setMode(i18nModeForLanguage(lang));
  } catch (e) {
    AppLog.debug('player', '后台音频服务读取语言设置失败: $e');
  }
}

Future<void> initWatchAudioService() async {
  if (_started) return;
  _started = true;
  await _applyPersistedLanguage();
  try {
    final h = await asrv.AudioService.init(
      builder: WatchAudioHandler.new,
      config: asrv.AudioServiceConfig(
        androidNotificationChannelId: 'com.xianyumusic.watch.channel.audio',
        androidNotificationChannelName: tr('弦予音乐播放控制'),
        androidStopForegroundOnPause: false,
        androidNotificationIcon: 'drawable/ic_notification',
      ),
    );
    audioHandler = h;
    final notifier = activePlayerNotifier;
    if (notifier != null) h.bindNotifier(notifier);
  } catch (e, st) {
    _started = false;
    AppLog.warn('player', '初始化后台音频服务失败: $e\n$st');
  }
}
