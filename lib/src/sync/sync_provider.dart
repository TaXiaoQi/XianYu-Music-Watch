import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_provider.dart';
import '../cloud/cloud_credentials_store.dart';
import '../cloud/cloud_folder_selection_store.dart';
import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_parse.dart';
import '../core/settings.dart';
import '../favorites/favorites_provider.dart';
import '../i18n/i18n.dart';
import '../plugin/plugin_provider.dart';
import '../plugin/plugin_subscriptions.dart';
import '../plugin/plugin_sync_crypto.dart';
import '../plugin/plugin_update_tombstones.dart';
import '../plugin/plugin_user_vars.dart';
import '../rust/api.dart' as rust;
import 'playlist_store.dart';
import 'settings_sync.dart';

part 'sync_favorites.dart';
part 'sync_playlists.dart';
part 'sync_plugins.dart';
part 'sync_settings.dart';

/// 账号云同步状态快照。
class SyncState {
  final bool autoSync;
  final bool syncing;
  final DateTime? lastSyncAt;
  final String lastSummary;
  final String? error;

  const SyncState({
    this.autoSync = true,
    this.syncing = false,
    this.lastSyncAt,
    this.lastSummary = '',
    this.error,
  });

  SyncState copyWith({
    bool? autoSync,
    bool? syncing,
    DateTime? lastSyncAt,
    String? lastSummary,
    String? error,
    bool clearError = false,
  }) => SyncState(
    autoSync: autoSync ?? this.autoSync,
    syncing: syncing ?? this.syncing,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    lastSummary: lastSummary ?? this.lastSummary,
    error: clearError ? null : (error ?? this.error),
  );
}

/// 账号云同步控制器（设置/凭据/收藏/插件/歌单编排）。
class SyncNotifier extends StateNotifier<SyncState> {
  SyncNotifier(this._ref) : super(const SyncState()) {
    unawaited(_init());
    _ref.listen<AuthState>(authProvider, (prev, next) {
      final wasIn = prev?.isLoggedIn ?? false;
      if (!wasIn && next.isLoggedIn) {
        unawaited(syncOnLoginSuccess());
        _startAutoTimer();
      } else if (wasIn && !next.isLoggedIn) {
        unawaited(_onLogout());
      }
    });
    // 网盘凭据变更（绑定/解绑/轮换）→ 防抖后自动上传
    CloudCredentialsStore.instance.onPersisted = _scheduleCloudCredsUpload;
    // 网盘目录选择变更（同步合并）→ 随凭据密封串一并上传
    CloudFolderSelectionStore.instance.onPersisted = _scheduleCloudCredsUpload;
    // sync 层向 core 注册设置变更打点（避免 core/settings 反向依赖 sync）
    settingsChangedListener = markWatchSettingsChanged;
  }

  final Ref _ref;
  static const _autoKey = 'watch_sync_auto_v1';
  static const _loginSyncedKey = 'watch_sync_login_synced_v1';
  static const _syncedFavKey = 'watch_synced_fav_paths_v1';
  static const _cloudPluginIdsKey = 'watch_sync_cloud_plugin_ids_v1';

  bool _loginSyncInProgress = false;
  bool _pendingCredsUpload = false;
  Timer? _autoTimer;
  Timer? _cloudCredsUploadTimer;

  @override
  void dispose() {
    _autoTimer?.cancel();
    _cloudCredsUploadTimer?.cancel();
    final credsStore = CloudCredentialsStore.instance;
    if (credsStore.onPersisted == _scheduleCloudCredsUpload) {
      credsStore.onPersisted = null;
    }
    final folderStore = CloudFolderSelectionStore.instance;
    if (folderStore.onPersisted == _scheduleCloudCredsUpload) {
      folderStore.onPersisted = null;
    }
    if (settingsChangedListener == markWatchSettingsChanged) {
      settingsChangedListener = null;
    }
    super.dispose();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    state = state.copyWith(autoSync: prefs.getBool(_autoKey) ?? true);
    _startAutoTimer();
  }

  Future<void> setAutoSync(bool v) async {
    state = state.copyWith(autoSync: v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoKey, v);
    _startAutoTimer();
  }

  void _startAutoTimer() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (!state.autoSync || !_ref.read(authProvider).isLoggedIn) return;
    _autoTimer = Timer.periodic(const Duration(hours: 1), (_) => _autoTick());
  }

  Future<void> _autoTick() async {
    if (state.syncing || !_ref.read(authProvider).isLoggedIn) return;
    // 凭据先拉后传：其他端（手机/桌面）绑定/轮换的变更按周期到达本端；
    // LWW 门控在 _syncCloudCredsDownload 内部（本地较新跳过、无变化不落盘），
    // 密封串仅 KB 级，小时级周期不增加可感知流量
    try {
      await _syncCloudCredsDownload();
      await syncUpload();
    } catch (e) {
      AppLog.warn('sync', '自动同步失败（下个周期重试）: $e');
    }
  }

  Future<void> syncOnLoginSuccess() async {
    if (!state.autoSync || _loginSyncInProgress) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_loginSyncedKey) == true) {
      return;
    }
    _loginSyncInProgress = true;
    try {
      await syncAll();
    } finally {
      _loginSyncInProgress = false;
    }
  }

  Future<void> _onLogout() async {
    _autoTimer?.cancel();
    _autoTimer = null;
    _cloudCredsUploadTimer?.cancel();
    _cloudCredsUploadTimer = null;
    _pendingCredsUpload = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_loginSyncedKey);
    await prefs.remove(_syncedFavKey);
    state = SyncState(autoSync: state.autoSync);
  }

  /// 凭据落盘触发：防抖 3s 合并短时间内的多次变更（如连续绑定多盘）。
  void _scheduleCloudCredsUpload() {
    if (_loginSyncInProgress) return; // 登录同步流程内会统一上传，避免重复
    _cloudCredsUploadTimer?.cancel();
    _cloudCredsUploadTimer = Timer(const Duration(seconds: 3), () {
      _cloudCredsUploadTimer = null;
      if (!_ref.read(authProvider).isLoggedIn) return;
      if (state.syncing) {
        // 同步进行中不丢调度：本轮 _runSteps 结束后补传
        _pendingCredsUpload = true;
        return;
      }
      unawaited(_runScheduledCloudCredsUpload());
    });
  }

  Future<void> _runScheduledCloudCredsUpload() async {
    try {
      await _syncCloudCredsUpload();
    } catch (e) {
      AppLog.warn('sync', '网盘凭据自动上传失败（下次触发重试）: $e');
    }
  }

  Future<Map<String, dynamic>> _action(
    String action,
    Map<String, dynamic> body,
  ) async {
    if (!_ref.read(authProvider).isLoggedIn) {
      throw AuthException(tr('请先登录'));
    }
    return _ref.read(authProvider.notifier).requestAction(action, body);
  }

  String? get _ciyuanxiId => _ref.read(authProvider).user?.ciyuanxiId;

  Future<void> _runSteps(
    String doneLabel,
    List<(String, Future<void> Function())> steps,
  ) async {
    if (state.syncing) return;
    state = state.copyWith(syncing: true, clearError: true);
    final errors = <String>[];
    for (final (label, run) in steps) {
      try {
        await run();
      } catch (e) {
        errors.add(
          tr('{label}：{e}', {
            'label': label,
            'e': e is AuthException
                ? localizeMessage(e.message)
                : localizeError(e),
          }),
        );
      }
    }
    final prefs = await SharedPreferences.getInstance();
    if (errors.isEmpty) {
      await prefs.setBool(_loginSyncedKey, true);
    }
    final joiner = I18n.mode == I18nMode.en ? '; ' : '；';
    state = state.copyWith(
      syncing: false,
      lastSyncAt: DateTime.now(),
      lastSummary: errors.isEmpty
          ? doneLabel
          : tr('部分完成（{e}）', {'e': errors.join(joiner)}),
      error: errors.isEmpty ? null : errors.join(joiner),
    );
    if (_pendingCredsUpload &&
        !_loginSyncInProgress &&
        _ref.read(authProvider).isLoggedIn) {
      _pendingCredsUpload = false;
      _scheduleCloudCredsUpload();
    }
  }

  Future<void> syncDownload() => _runSteps(tr('下载完成'), [
    (tr('设置下载'), _syncSettingsDownload),
    (tr('收藏下载'), _syncFavoritesDownload),
    (tr('插件下载'), _syncPluginsDownload),
    (tr('歌单下载'), _syncPlaylistsDownload),
    (tr('网盘账号下载'), _syncCloudCredsDownload),
  ]);

  Future<void> syncUpload() => _runSteps(tr('上传完成'), [
    (tr('收藏上传'), _syncFavoritesUpload),
    (tr('插件上传'), _syncPluginsUpload),
    (tr('网盘账号上传'), _syncCloudCredsUpload),
    (tr('设置上传'), _syncSettingsUpload),
  ]);

  Future<void> syncAll() => _runSteps(tr('全量同步完成'), [
    (tr('网盘账号下载'), _syncCloudCredsDownload), // 凭据先拉：登录即得手机端绑定
    (tr('设置下载'), _syncSettingsDownload),
    (tr('收藏下载'), _syncFavoritesDownload),
    (tr('插件下载'), _syncPluginsDownload),
    (tr('歌单下载'), _syncPlaylistsDownload),
    (tr('收藏上传'), _syncFavoritesUpload),
    (tr('插件上传'), _syncPluginsUpload),
    (tr('网盘账号上传'), _syncCloudCredsUpload),
    (tr('设置上传'), _syncSettingsUpload),
  ]);

  static String _encodeRevBase64(String s) =>
      String.fromCharCodes(base64Encode(utf8.encode(s)).codeUnits.reversed);

  static String _decodeRevBase64(String s) =>
      utf8.decode(base64Decode(String.fromCharCodes(s.codeUnits.reversed)));
}

// ─── 共享小工具 ───────────────────────────────────────────

/// http(s) URL 判定（链接型插件识别，对齐桌面端/Core 单点
/// plugins::sync_fingerprint::is_http_prefix：大小写不敏感、不做 trim；
/// 语义由 test/fixtures/sync_fingerprint.json fixture 锁定）
bool _isHttpUrl(String s) =>
    RegExp(r'^https?://', caseSensitive: false).hasMatch(s);

// 仅供测试：Core sync_fingerprint 单点 fixture 锁定入口
bool pluginHasHttpSourceForTest(String sourceUrl, String filePath) =>
    _isHttpUrl(sourceUrl) || _isHttpUrl(filePath);

Map<String, dynamic> _asMap(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const {};

String? _httpCover(Object? v) {
  final s = v?.toString() ?? '';
  return s.startsWith('http://') || s.startsWith('https://') ? s : null;
}

String? _lxSourceOf(String path) {
  if (!path.startsWith('lx://')) return null;
  final rest = path.substring('lx://'.length);
  final slash = rest.indexOf('/');
  return slash <= 0 ? null : rest.substring(0, slash);
}

String? _lxSongmidOf(String path) {
  if (!path.startsWith('lx://')) return null;
  final rest = path.substring('lx://'.length);
  final slash = rest.indexOf('/');
  return slash < 0 ? null : rest.substring(slash + 1);
}

final syncProvider = StateNotifierProvider<SyncNotifier, SyncState>(
  SyncNotifier.new,
);
