import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';

import 'package:xianyu_client_shared/cloud_bridge.dart';

import '../rust/api.dart' as api;
import '../rust/frb_generated.dart' as frb;

final rustInitProvider = FutureProvider<void>((ref) async {
  final knownPlatform =
      !kIsWeb &&
      (Platform.isAndroid ||
          Platform.isWindows ||
          Platform.isIOS ||
          Platform.isMacOS ||
          Platform.isLinux);
  await frb.RustLib.init(
    forceSameCodegenVersion: false,
    externalLibrary: knownPlatform
        ? null
        : ExternalLibrary.open('libxianyu_core.so'),
  );
  bindCloudRustBridge(
    cloudProxy: api.cloudProxy,
    fetchPlaylist: ({required String source, required String rawId}) =>
        api.fetchPlaylistFromSource(source: source, rawId: rawId),
    verifyFallbackConfig:
        ({
          required String configJson,
          required String signature,
          String? keyId,
        }) => api.verifyFallbackConfigSignature(
          configJson: configJson,
          signature: signature,
          keyId: keyId,
        ),
  );
});
