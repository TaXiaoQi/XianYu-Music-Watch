import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/fallback_modules_sync.dart';

import '../../auth/auth_provider.dart';
import 'registry.dart';

export 'package:xianyu_client_shared/fallback_modules_sync.dart'
    show normalizeServerFallbackConfig, syncFallbackModulesFrom;

Timer? _timer;

Future<bool> syncFallbackModules(AuthNotifier api) =>
    syncFallbackModulesFrom(api.fetchFallbackModules);

void initFallbackModuleSync(ProviderContainer container) {
  _initFallbackModuleSync(() => container.read(authProvider.notifier));
}

void initFallbackModuleSyncFromRef(Ref ref) {
  _initFallbackModuleSync(() => ref.read(authProvider.notifier));
}

void _initFallbackModuleSync(AuthNotifier Function() auth) {
  if (_timer != null) return;
  configureFallbackModules(
    reportEvent: (eventType, detail) {
      try {
        unawaited(
          auth().reportError(
            errorType: eventType,
            errorMessage: detail,
            page: 'fallback_module',
          ),
        );
      } catch (_) {
        // 上报失败不影响兜底模块主流程
      }
    },
  );
  unawaited(() async {
    await cleanupLegacyFallbackModuleCache();
    await sanitizeFallbackConfigCache();
    unawaited(syncFallbackModules(auth()));
  }());
  _timer = Timer.periodic(fallbackSyncInterval, (_) {
    unawaited(syncFallbackModules(auth()));
  });
}
