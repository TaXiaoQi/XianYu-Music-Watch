import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_provider.dart';
import '../cloud/cloud_credentials_store.dart';
import '../cloud/cloud_folder_selection_store.dart';
import '../core/application_logger.dart';
import '../core/settings.dart';
import '../i18n/i18n.dart';
import 'settings_sync.dart';
import 'sync_v3_watch.dart';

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

/// 账号云同步控制器：主同步链路统一走 Sync V3 记录级增量同步
/// （收藏/歌单/歌单曲目/插件/订阅/设置/网盘凭据由 `runWatchV3Sync` 处理），
/// 旧的 V2 整包快照拉推已移除，避免新旧快照互相覆盖导致数据回跳。
class SyncNotifier extends StateNotifier<SyncState> {
  SyncNotifier(this._ref) : super(const SyncState()) {
    unawaited(_init());
    _ref.listen<AuthState>(authProvider, (prev, next) {
      final wasIn = prev?.isLoggedIn ?? false;
      if (!wasIn && next.isLoggedIn) {
        unawaited(syncOnLoginSuccess());
        _startAutoTimer();
      } else if (wasIn && !next.isLoggedIn) {
        _onLogout();
      }
    });
    // 网盘凭据变更（绑定/解绑/轮换）→ 防抖后走 V3 上传
    CloudCredentialsStore.instance.onPersisted = _scheduleCloudCredsUpload;
    // 网盘目录选择变更（同步合并）→ 随凭据密封串一并上传
    CloudFolderSelectionStore.instance.onPersisted = _scheduleCloudCredsUpload;
    // sync 层向 core 注册设置变更打点（避免 core/settings 反向依赖 sync）
    settingsChangedListener = markWatchSettingsChanged;
  }

  final Ref _ref;
  static const _autoKey = 'watch_sync_auto_v1';

  bool _loginSyncInProgress = false;
  bool _v3Running = false;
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
    try {
      await syncUpload();
    } catch (e) {
      AppLog.warn('sync', '自动同步失败（下个周期重试）: $e');
    }
  }

  /// Sync V3 记录级增量同步：登录/冷启动恢复、周期定时与手动同步的唯一
  /// 账号同步实现。独立防重入，异常不外抛（记录日志由下次触发重试），
  /// 不影响 phone link 与收听统计上报。
  Future<void> runV3Safe() async {
    if (_v3Running || !_ref.read(authProvider).isLoggedIn) return;
    _v3Running = true;
    try {
      await runWatchV3Sync(_ref);
    } catch (e) {
      AppLog.warn('sync', 'Sync V3 增量同步失败（下次触发重试）: $e');
    } finally {
      _v3Running = false;
    }
  }

  Future<void> syncOnLoginSuccess() async {
    if (!state.autoSync || _loginSyncInProgress) return;
    _loginSyncInProgress = true;
    try {
      await syncAll();
    } finally {
      _loginSyncInProgress = false;
    }
  }

  void _onLogout() {
    _autoTimer?.cancel();
    _autoTimer = null;
    _cloudCredsUploadTimer?.cancel();
    _cloudCredsUploadTimer = null;
    _pendingCredsUpload = false;
    state = SyncState(autoSync: state.autoSync);
  }

  /// 凭据落盘触发：防抖 3s 合并短时间内的多次变更（如连续绑定多盘），
  /// 触发 V3 统一推送（cloud_creds 域与其它域共享游标/状态）。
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
      await runV3Safe();
    } catch (e) {
      AppLog.warn('sync', '网盘凭据自动同步失败（下次触发重试）: $e');
    }
  }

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

  /// 手动「下载」：V3 增量同步本身含拉取（push 后按游标 pull），只走 V3。
  Future<void> syncDownload() =>
      _runSteps(tr('下载完成'), [(tr('增量同步'), runV3Safe)]);

  /// 手动「上传」：V3 增量同步先推 outbox 再拉取，只走 V3。
  Future<void> syncUpload() => _runSteps(tr('上传完成'), [(tr('增量同步'), runV3Safe)]);

  /// 登录自动同步 / 手动全量：V3 单链路完成推送与增量拉取。
  Future<void> syncAll() => _runSteps(tr('全量同步完成'), [(tr('增量同步'), runV3Safe)]);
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

final syncProvider = StateNotifierProvider<SyncNotifier, SyncState>(
  SyncNotifier.new,
);
