import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';

import 'package:xianyu_client_shared/cloud_bridge.dart';

import '../rust/api.dart' as api;
import '../rust/frb_generated.dart' as frb;
import 'storage_management_service.dart';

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
    rsaPkcs1Hex: api.rsaPkcs1EncryptHex,
    rsaPkcs1B64: api.rsaPkcs1EncryptB64,
    aesEcbPkcs7B64: api.aesEcbPkcs7EncryptB64,
    parseSpki: ({required String b64Key}) {
      final p = api.parseSpkiPublicKey(b64Key: b64Key);
      return p == null ? null : (p.modulusHex, p.exponentHex);
    },
    getLibraryFolders: api.getLibraryFolders,
    addLibraryFolder: api.addLibraryFolder,
    removeLibraryFolder: api.removeLibraryFolder,
    resolveQsPlay: api.resolveQsPlay,
    normalizeMediaRequestHeaders: api.mediaNormalizeRequestHeaders,
    pluginCookieHeader: api.pluginEngineCookieHeaderForDomain,
    lxSearch: api.lxSearch,
    txSearchAlbums: api.txSearchAlbums,
    txAlbumSongs: api.txAlbumSongs,
    txBatchTrackInterval: api.txBatchTrackInterval,
    lxSearchPlaylists: api.lxSearchPlaylists,
    lxPlaylistTracks: api.lxPlaylistTracks,
    lxToplistBoards: api.lxToplistBoards,
    lxToplistBoardSongs: api.lxToplistBoardSongs,
    fetchPlaylist: api.fetchPlaylistFromSource,
    verifyFallbackConfig: api.verifyFallbackConfigSignature,
  );
  bindStorageManagementBridge();
});
