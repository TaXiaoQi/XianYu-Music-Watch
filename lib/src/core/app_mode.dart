import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// 联动/独立模式状态（仅负责状态与持久化，副作用由 app 层 Coordinator 编排）。
class AppModeNotifier extends Notifier<String> {
  static String _seeded = appModeLink;

  static void seed(String mode) => _seeded = mode;

  @override
  String build() => _seeded;

  bool get isLink => state == appModeLink;
  bool get isStandalone => state == appModeStandalone;

  Future<void> change(String mode) async {
    if (mode != appModeLink && mode != appModeStandalone) return;
    if (mode == state) return;
    state = mode;
    unawaited(writeAppMode(mode).catchError((_) {}));
  }
}

final appModeProvider = NotifierProvider<AppModeNotifier, String>(
  AppModeNotifier.new,
);
