import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:xianyu_client_shared/storage_management_bridge.dart';
import 'package:xianyu_client_shared/storage_management_service.dart';

import '../rust/api.dart' as frb;

/// 绑定共享 Dart 存储服务的 FRB 桥（RustLib.init 成功后调用一次，幂等）。
void bindStorageManagementBridge() {
  bindStorageRustBridge(
    storageReport: frb.storageReport,
    clearStorageCategory: frb.clearStorageCategory,
    clearAllStorageCaches: frb.clearAllStorageCaches,
    vacuumLibraryDb: frb.vacuumLibraryDb,
  );
}

/// 手表实际存在的私有目录：流缓存目录由 Rust 层按 Core 当前生效值自动补齐。
Future<Map<String, String>> buildWatchStoragePaths() async {
  final support = await getApplicationSupportDirectory();
  final temp = await getTemporaryDirectory();
  final xianyuDir = p.join(support.path, 'xianyu');
  return <String, String>{
    'coverCacheDir': p.join(xianyuDir, 'cover_cache'),
    // 只传专属解密临时目录，不把整个应用缓存根目录交给清理器。
    'tempDir': p.join(temp.path, 'xianyu_decrypt'),
    'dbPath': p.join(xianyuDir, 'library.db'),
  };
}

final storageManagementServiceProvider = Provider<StorageManagementService>(
  (ref) => StorageManagementService(buildPaths: buildWatchStoragePaths),
);
