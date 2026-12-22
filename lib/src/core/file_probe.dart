import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'application_logger.dart';

/// 异步探测本地文件是否存在（供 UI 通过 provider 订阅，避免 build 内同步 I/O）。
final localFileExistsProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, path) async {
    if (path.isEmpty) return false;
    try {
      return await File(path).exists();
    } catch (e) {
      AppLog.debug('file', '探测本地文件失败: $e');
      return false;
    }
  },
);

/// 异步筛选实际存在的目录（UI 不直接访问 dart:io）。
Future<List<String>> existingDirectories(List<String> candidates) async {
  final found = <String>[];
  for (final dir in candidates) {
    try {
      if (await Directory(dir).exists()) found.add(dir);
    } catch (e) {
      AppLog.debug('file', '探测本地目录失败($dir): $e');
    }
  }
  return found;
}
