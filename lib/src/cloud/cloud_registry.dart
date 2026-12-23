import 'package:xianyu_client_shared/cloud_registry_core.dart';

import 'cloud_provider.dart';

export 'package:xianyu_client_shared/cloud_registry_core.dart'
    show cloudProviderByIdIn, cloudProviders, createCloudProviders;

/// 按 id 取已注册 Provider；非法 id 以明确 ArgumentError 暴露给调用方。
CloudProvider requireCloudProvider(String id) {
  final provider = cloudProviderById(id);
  if (provider == null) {
    throw ArgumentError.value(id, 'providerId', 'unknown cloud provider');
  }
  return provider;
}

/// 按 id 查找；未注册返回 null。
CloudProvider? cloudProviderById(String id) {
  return cloudProviderByIdIn(cloudProviders, id);
}
