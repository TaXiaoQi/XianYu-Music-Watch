import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/db_path.dart';
import '../core/json_parse.dart';
import '../rust/api.dart';

/// 本地扫描目录配置。
class ScanFolder {
  final String path;
  final int songCount;
  const ScanFolder({required this.path, required this.songCount});

  factory ScanFolder.fromJson(Map<String, dynamic> j) => ScanFolder(
    path: jsonStringOrNull(j['path']) ?? '',
    songCount: jsonNumOrNull(j['song_count'])?.toInt() ?? 0,
  );
}

/// 本地扫描目录控制器（增删与刷新）。
class ScanFoldersNotifier extends AsyncNotifier<List<ScanFolder>> {
  @override
  Future<List<ScanFolder>> build() => _load();

  Future<List<ScanFolder>> _load() async {
    final dbPath = await ref.read(dbPathProvider.future);
    final jsonStr = await getLibraryFolders(dbPath: dbPath);
    final list = decodeJsonList(
      jsonStr,
    ).map((e) => ScanFolder.fromJson(asJsonMap(e))).toList();
    return list;
  }

  Future<void> addFolder(String path) async {
    final dbPath = await ref.read(dbPathProvider.future);
    await addLibraryFolder(dbPath: dbPath, path: path);
    state = AsyncData(await _load());
  }

  Future<void> removeFolder(String path) async {
    final dbPath = await ref.read(dbPathProvider.future);
    await removeLibraryFolder(dbPath: dbPath, path: path);
    state = AsyncData(await _load());
  }

  Future<void> refresh() async {
    state = AsyncData(await _load());
  }
}

final scanFoldersProvider =
    AsyncNotifierProvider<ScanFoldersNotifier, List<ScanFolder>>(
      ScanFoldersNotifier.new,
    );
