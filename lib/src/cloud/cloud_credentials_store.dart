import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/cloud_credentials_store.dart';

export 'package:xianyu_client_shared/cloud_credentials_store.dart';

/// 网盘凭据仓库 provider：UI 通过注入读取，不直接依赖全局单例。
final cloudCredentialsStoreProvider = Provider<CloudCredentialsStore>(
  (ref) => CloudCredentialsStore.instance,
);
