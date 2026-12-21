import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_provider.dart';
import '../cloud/cloud_credentials_store.dart';
import '../cloud/cloud_folder_selection_store.dart';
import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/settings.dart';
import '../favorites/favorites_provider.dart';
import '../i18n/i18n.dart';
import '../plugin/plugin_provider.dart';
import '../plugin/plugin_subscriptions.dart';
import '../plugin/plugin_sync_crypto.dart';
import '../plugin/plugin_user_vars.dart';
import '../rust/api.dart' as rust;
import 'playlist_store.dart';
import 'plugin_update_tombstones.dart';
import 'settings_sync.dart';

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
    CloudCredentialsStore.onPersisted = _scheduleCloudCredsUpload;
    // 网盘目录选择变更（同步合并）→ 随凭据密封串一并上传
    CloudFolderSelectionStore.onPersisted = _scheduleCloudCredsUpload;
  }

  final Ref _ref;
  static const _autoKey = 'watch_sync_auto_v1';
  static const _loginSyncedKey = 'watch_sync_login_synced_v1';
  static const _syncedFavKey = 'watch_synced_fav_paths_v1';
  static const _cloudPluginIdsKey = 'watch_sync_cloud_plugin_ids_v1';

  bool _loginSyncInProgress = false;
  Timer? _autoTimer;
  Timer? _cloudCredsUploadTimer;

  @override
  void dispose() {
    _autoTimer?.cancel();
    _cloudCredsUploadTimer?.cancel();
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
    await _syncCloudCredsDownload();
    await syncUpload();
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
      if (!_ref.read(authProvider).isLoggedIn) return;
      if (state.syncing) return;
      unawaited(_syncCloudCredsUpload());
    });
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

  // ─── 设置（三层模型：公共层逐字段 LWW + 平台层单节 LWW）────

  /// 拉取快照（settings_sync_download 按 platform 分文件），返回
  /// (settings, uploadedAtMs)；云端无数据返回 null。
  Future<(Map<String, dynamic>, int)?> _fetchSettingsSnapshot(
    String platform,
  ) async {
    final data = await _action('settings_sync_download', {
      'user_id': _ciyuanxiId,
      'platform': platform,
    });
    final settings = data['settings'];
    if (settings is! Map || settings.isEmpty) return null;
    int at = 0;
    final ts = data['timestamp'];
    if (ts is num && ts > 0) {
      at = (ts * 1000).round();
    } else {
      final s = data['uploaded_at'];
      if (s is String && s.isNotEmpty) {
        at = DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0;
      }
    }
    return (settings.cast<String, dynamic>(), at);
  }

  /// 云端快照里的分节账本（缺失的分节回落整包 uploaded_at）
  Map<String, int> _cloudSectionTsOf(
    Map<String, dynamic> snapshot,
    int uploadedAtMs,
    Iterable<String> keys,
  ) {
    final ledgerRaw = snapshot['__sectionTs__'];
    final ledger = ledgerRaw is Map
        ? sanitizeTsMap(ledgerRaw)
        : <String, int>{};
    return {for (final k in keys) k: ledger[k] ?? uploadedAtMs};
  }

  /// 公共层：canonical 字段逐字段 LWW（settings_common.json）。
  /// 云端较新字段落地本地，本端较新字段与云端缺失字段随合并视图上传。
  Future<void> _syncCommonSettings() async {
    final fetched = await _fetchSettingsSnapshot('common');
    final local = await _ref.read(settingsProvider.future);
    final localTs = await readWatchCommonTs();
    final now = DateTime.now().millisecondsSinceEpoch;

    Map<String, dynamic> cloudPayload = const {};
    Map<String, int> cloudTs = {};
    if (fetched != null) {
      final (snapshot, at) = fetched;
      cloudPayload = Map<String, dynamic>.from(snapshot)
        ..remove('__sectionTs__');
      cloudTs = _cloudSectionTsOf(snapshot, at, kCommonSettingKeys);
    }

    var merged = local;
    final uploadTs = Map<String, int>.from(localTs);
    final uploadPayload = <String, dynamic>{};
    for (final key in kCommonSettingKeys) {
      final cts = cloudTs[key] ?? 0;
      final lts = localTs[key] ?? 0;
      final cloudHas = cloudPayload.containsKey(key);
      if (cts > lts && cloudHas) {
        merged = applyWatchCommonSettings(merged, {key: cloudPayload[key]});
        uploadTs[key] = cts;
      } else {
        uploadTs[key] = lts;
        if (lts > cts || !cloudHas) {
          // 本端较新，或云端缺失该字段（公共层首次入网）：推本端值
          uploadPayload[key] = watchCommonToSyncMap(merged)[key];
          if (lts <= 0) uploadTs[key] = now;
        }
      }
    }

    if (!identical(merged, local)) {
      await _ref.read(settingsProvider.notifier).saveAll(merged);
    }
    await writeWatchCommonTs(uploadTs);
    if (uploadPayload.isEmpty) return;
    await _action('settings_sync_upload', {
      'user_id': _ciyuanxiId,
      'platform': 'common',
      'settings': {...uploadPayload, '__sectionTs__': uploadTs},
    });
  }

  /// 平台层：腕上端特有字段（hubEntryOrder）单节 LWW（settings_watch.json）。
  Future<void> _syncPlatformSettings({required bool uploadOnly}) async {
    final fetched = await _fetchSettingsSnapshot('watch');
    final local = await _ref.read(settingsProvider.future);
    final localTs = await readWatchPlatformTs();
    final now = DateTime.now().millisecondsSinceEpoch;

    Map<String, dynamic>? cloudPayload;
    var cloudTs = 0;
    if (fetched != null) {
      final (snapshot, at) = fetched;
      cloudPayload = Map<String, dynamic>.from(snapshot)
        ..remove('__sectionTs__');
      cloudTs = _cloudSectionTsOf(snapshot, at, const ['watch'])['watch'] ?? 0;
    }

    // 云端较新 → 落地
    if (!uploadOnly && cloudPayload != null && cloudTs > localTs) {
      await _ref
          .read(settingsProvider.notifier)
          .saveAll(applyWatchPlatformSettings(local, cloudPayload));
      await writeWatchPlatformTs(cloudTs);
      return;
    }
    // 本端较新 / 云端无数据 / 持平但有差异 → 上传
    final contentDiff =
        cloudPayload != null &&
        cloudTs <= localTs &&
        jsonEncode(watchPlatformToSyncMap(local)) != jsonEncode(cloudPayload);
    if (localTs > cloudTs || cloudPayload == null || contentDiff) {
      final ts = localTs > cloudTs ? localTs : now;
      await _action('settings_sync_upload', {
        'user_id': _ciyuanxiId,
        'platform': 'watch',
        'settings': {
          ...watchPlatformToSyncMap(local),
          '__sectionTs__': {'watch': ts},
        },
      });
      await writeWatchPlatformTs(ts);
    }
  }

  Future<void> _syncSettingsDownload() async {
    await _syncCommonSettings();
    await _syncPlatformSettings(uploadOnly: false);
  }

  Future<void> _syncSettingsUpload() async {
    await _syncCommonSettings();
    await _syncPlatformSettings(uploadOnly: true);
  }

  // ─── 网盘凭据（与移动端 CloudCredsSyncService 同协议）────

  /// 上传本地密封的网盘凭据串（账号派生密钥加密，服务端只见密文）。
  /// 双钟门控（对齐 Core needs_upload）：本地无未对齐变更时跳过；上传
  /// 成功后 markSynced 对齐时钟。未绑定任何盘且从未变更时静默跳过。
  Future<void> _syncCloudCredsUpload() async {
    final uid = _ciyuanxiId ?? '';
    if (uid.isEmpty) return;
    final store = CloudCredentialsStore.instance;
    await store.ensureLoaded();
    if (!store.needsUpload) return;
    final sealed = await store.exportForSync(uid);
    if (sealed == null || sealed.isEmpty) return;
    await _action('cloud_creds_upload', {'user_id': uid, 'sealed': sealed});
    await store.markSynced();
  }

  /// 拉取云端网盘凭据串并合并；云端无数据时静默跳过。
  Future<void> _syncCloudCredsDownload() async {
    final uid = _ciyuanxiId ?? '';
    if (uid.isEmpty) return;
    final data = await _action('cloud_creds_download', {'user_id': uid});
    final sealed = data['sealed'];
    if (sealed is! String || sealed.isEmpty) return;
    // v2 LWW 合并进本地（云端较新整体替换 / 本地较新跳过 / v1 旧串并集
    // 合并）；合并触发的 onPersisted 自动上传在登录同步流程内被
    // _loginSyncInProgress 抑制，手动路径则由 needsUpload 门控后推 v2
    await CloudCredentialsStore.instance.importFromSync(sealed, uid);
  }

  // ─── 收藏 ───────────────────────────────────────────────

  Future<void> _syncFavoritesDownload() async {
    final data = await _action('favorites_sync_download', {
      'user_id': _ciyuanxiId,
    });
    final favs = ((data['favorites'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    final deletedPaths = ((data['deleted_paths'] as List?) ?? const [])
        .whereType<String>()
        .toSet();
    final cloudPaths = favs
        .map((e) => (e['path'] as String?) ?? '')
        .where((p) => p.isNotEmpty)
        .toSet();
    final prefs = await SharedPreferences.getInstance();
    final tracked = (prefs.getStringList(_syncedFavKey) ?? []).toSet();
    final gone = tracked.where((p) => !cloudPaths.contains(p)).toList();
    if (gone.isNotEmpty) {
      await _ref.read(favoritesProvider.notifier).removeByPaths(gone);
      tracked.removeAll(gone);
      await prefs.setStringList(_syncedFavKey, tracked.toList());
    }
    // 云端删除广播裁剪：其他端删除的收藏真删本地（兜底差集清理：
    // 从未上传、不在 tracked 的本地副本也按账本裁掉），并从 tracked
    // 清除，避免下次上传把已删条目重新推导为 delete_paths（账本复活）
    if (deletedPaths.isNotEmpty) {
      await _ref.read(favoritesProvider.notifier).removeByPaths(deletedPaths);
      final trackedBefore = tracked.length;
      tracked.removeAll(deletedPaths);
      if (tracked.length != trackedBefore) {
        await prefs.setStringList(_syncedFavKey, tracked.toList());
      }
    }
    // 云端现有收藏记入同步账本：之后在本地删除它们才能在下次上传生成
    // delete_paths，否则会被云端旧数据复活
    final addedTracked = cloudPaths
        .where((p) => !deletedPaths.contains(p) && tracked.add(p))
        .toList();
    if (addedTracked.isNotEmpty) {
      await prefs.setStringList(_syncedFavKey, tracked.toList());
    }
    if (favs.isEmpty) return;
    final notifier = _ref.read(favoritesProvider.notifier);
    for (final item in favs) {
      final path = item['path'] as String? ?? '';
      if (path.isEmpty) continue;
      final musicInfo = _asMap(item['musicInfo']);
      var source = item['source'] as String?;
      var onlineInfoJson = item['onlineInfoJson'] as String?;
      final hasMobileJson =
          (item['onlineSongJson'] as String?)?.isNotEmpty == true ||
          onlineInfoJson?.isNotEmpty == true;
      if (!hasMobileJson && musicInfo.isNotEmpty) {
        source ??= musicInfo['source'] as String? ?? _lxSourceOf(path);
        final mi = <String, dynamic>{'source': source, ...musicInfo};
        if (mi['songmid'] == null) mi['songmid'] = _lxSongmidOf(path);
        onlineInfoJson = jsonEncode(mi);
      }
      await notifier.addIfAbsent(
        FavoriteEntry(
          path: path,
          title: (item['title'] ?? item['name'] ?? path.split('/').last)
              .toString(),
          artist: (item['artist'] ?? '').toString(),
          album: (item['album'] ?? '').toString(),
          durationMs: (item['duration'] as num?)?.toInt() ?? 0,
          coverUrl: (item['coverUrl'] as String?)?.isNotEmpty == true
              ? item['coverUrl'] as String?
              : _httpCover(musicInfo['img']),
          source: source,
          onlineSongJson: item['onlineSongJson'] as String?,
          onlineQuality: item['onlineQuality'] as String?,
          onlineInfoJson: onlineInfoJson,
          addedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
  }

  Future<void> _syncFavoritesUpload() async {
    final entries = _ref.read(favoritesProvider).entries;
    final payload = entries
        .map(
          (e) => {
            'title': e.title,
            'name': e.title,
            'path': e.path,
            'artist': e.artist,
            'album': e.album,
            'duration': e.durationMs,
            'coverUrl': e.coverUrl,
            'source': e.source,
            'onlineSongJson': e.onlineSongJson,
            'onlineQuality': e.onlineQuality,
            'onlineInfoJson': e.onlineInfoJson,
          },
        )
        .toList();
    final prefs = await SharedPreferences.getInstance();
    final currentPaths = entries.map((e) => e.path).toSet();
    final deletePaths = (prefs.getStringList(_syncedFavKey) ?? [])
        .where((p) => !currentPaths.contains(p))
        .toList();
    // 收藏全部清空时仍需上传 delete_paths（不能因列表为空提前返回，
    // 否则云端旧收藏会在下次下载时复活）
    if (payload.isEmpty && deletePaths.isEmpty) return;
    await _action('favorites_sync_upload', {
      'user_id': _ciyuanxiId,
      'favorites': payload,
      if (deletePaths.isNotEmpty) 'delete_paths': deletePaths,
      'merge': true,
    });
    await prefs.setStringList(_syncedFavKey, currentPaths.toList());
  }

  // ─── 插件 ───────────────────────────────────────────────

  static String _encodeRevBase64(String s) =>
      String.fromCharCodes(base64Encode(utf8.encode(s)).codeUnits.reversed);

  static String _decodeRevBase64(String s) =>
      utf8.decode(base64Decode(String.fromCharCodes(s.codeUnits.reversed)));

  Future<void> _syncPluginsDownload() async {
    final data = await _action('plugin_sync_download', {
      'user_id': _ciyuanxiId,
    });
    // 云端删除广播裁剪：其他端删除的订阅链接先移除，避免随后合并又加回
    final deletedSubUrls =
        ((data['deleted_subscription_urls'] as List?) ?? const [])
            .whereType<String>()
            .toSet();
    if (deletedSubUrls.isNotEmpty) {
      await _ref
          .read(pluginSubscriptionsProvider.notifier)
          .removeByUrls(deletedSubUrls);
    }
    final deletedPluginIds = ((data['deleted_plugin_ids'] as List?) ?? const [])
        .whereType<String>()
        .toSet();
    final cloudSubs = ((data['subscriptions'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    if (cloudSubs.isNotEmpty) {
      await _ref
          .read(pluginSubscriptionsProvider.notifier)
          .mergeFromCloud(cloudSubs);
    }
    final items = ((data['plugins'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    final cloudIds = items
        .map((e) => ((e['id'] as String?) ?? '').trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final prefs = await SharedPreferences.getInstance();
    final cloudInstalled = (prefs.getStringList(_cloudPluginIdsKey) ?? [])
        .toSet();
    // 差集（云端没有的 tracked id）+ 删除广播账本：其他端卸载的插件
    // 真删本地（账本 id 限定本地已装，避免对未装插件的无谓移除）
    final installedIds = _ref
        .read(pluginManagerProvider)
        .sources
        .map((s) => s.id)
        .toSet();
    final gonePlugins = <String>{
      ...cloudInstalled.where((id) => !cloudIds.contains(id)),
      ...deletedPluginIds.where(installedIds.contains),
    };
    if (gonePlugins.isNotEmpty) {
      final manager = _ref.read(pluginManagerProvider.notifier);
      for (final id in gonePlugins) {
        try {
          await manager.remove(id);
          cloudInstalled.remove(id);
        } catch (e) {
          AppLog.debug('sync', '清理云端已删插件失败: $e');
        }
      }
      await prefs.setStringList(_cloudPluginIdsKey, cloudInstalled.toList());
    }
    if (items.isEmpty) return;
    final manager = _ref.read(pluginManagerProvider.notifier);
    final engine = await _ref.read(pluginEngineProvider.future);
    final existingIds = (await engine.store.loadSources())
        .map((s) => s.id)
        .toSet();
    final installedNow = <String>{};
    final staleCloudIds = <String>{};
    final linkFetchFailures = <String>[];
    for (final item in items) {
      final cloudId = (item['id'] as String?)?.trim() ?? '';
      if (cloudId.isEmpty || existingIds.contains(cloudId)) continue;
      if (await PluginUpdateTombstones.contains(cloudId)) {
        // 更新换 id 的旧版本残留：不恢复，顺手从云端清掉，避免
        // 旧脚本被拉回后再次自报更新导致弹窗反复
        staleCloudIds.add(cloudId);
        continue;
      }
      var script = (item['script'] as String?) ?? '';
      if (item['scriptEncoded'] == true && script.isNotEmpty) {
        try {
          script = _decodeRevBase64(script);
        } catch (_) {
          // 解析兜底：跳过解码失败的云插件脚本
          continue;
        }
      }
      if (script.trim().isEmpty) {
        // 链接型插件（云端只存链接元数据，script 为空）：从源链接现拉
        // 脚本再安装（对齐桌面端；旧快照有脚本时不会走到这里）
        final srcUrl = ((item['sourceUrl'] as String?) ?? '').trim();
        final filePath = ((item['filePath'] as String?) ?? '').trim();
        final linkUrl = _isHttpUrl(srcUrl)
            ? srcUrl
            : (_isHttpUrl(filePath) ? filePath : '');
        if (linkUrl.isEmpty) continue;
        script = await fetchPluginScript(linkUrl) ?? '';
        if (script.trim().isEmpty) {
          final name = ((item['name'] as String?) ?? '').trim();
          linkFetchFailures.add(name.isEmpty ? linkUrl : name);
          AppLog.warn('sync', '链接型插件 "$name" 源链接拉取失败: $linkUrl');
          continue;
        }
      }
      try {
        final source = await manager.installFromScript(
          script,
          nameOverride: (item['name'] as String?)?.trim().isNotEmpty == true
              ? item['name'] as String
              : null,
          versionOverride:
              (item['version'] as String?)?.trim().isNotEmpty == true
              ? item['version'] as String
              : null,
          sourceUrl: (item['sourceUrl'] as String?)?.trim() ?? '',
        );
        if (item['enabled'] == false && source.enabled) {
          await manager.toggleEnabled(source.id);
        }
        // 用户变量解密恢复（与桌面/移动同步协议一致）
        final encBlock = item['userVariablesEncrypted'];
        if (encBlock is Map) {
          final ciyuanxiId = _ciyuanxiId;
          if (ciyuanxiId != null && ciyuanxiId.isNotEmpty) {
            final values = PluginUserVarCrypto.decrypt(
              ciyuanxiId,
              encBlock.cast<String, dynamic>(),
            );
            if (values != null && values.isNotEmpty) {
              await _ref
                  .read(pluginUserVarValuesProvider.notifier)
                  .save(source.id, values);
            }
          }
        }
        installedNow.add(source.id);
      } catch (e) {
        AppLog.warn('sync', '安装云同步插件失败: $e');
      }
    }
    if (installedNow.isNotEmpty) {
      final all = {...cloudInstalled, ...installedNow}.toList();
      await prefs.setStringList(_cloudPluginIdsKey, all);
    }
    if (staleCloudIds.isNotEmpty) {
      final ciyuanxiId = _ciyuanxiId;
      if (ciyuanxiId != null && ciyuanxiId.isNotEmpty) {
        try {
          await _action('plugin_sync_delete', {
            'user_id': ciyuanxiId,
            'plugin_ids': staleCloudIds.toList(),
          });
        } catch (e) {
          AppLog.debug('sync', '清理云端旧版本插件失败: $e');
        }
      }
    }
    if (linkFetchFailures.isNotEmpty) {
      // 链接型插件源拉取失败：明确报错（不中断其他同步步骤，由
      // _runSteps 汇总为「部分完成」提示）
      throw Exception(
        tr('链接型插件 {names} 源链接拉取失败（源可能已失效）', {
          'names': linkFetchFailures.join('、'),
        }),
      );
    }
  }

  Future<void> _syncPluginsUpload() async {
    final engine = await _ref.read(pluginEngineProvider.future);
    final sources = await engine.store.loadSources();
    final dir = await _ref.read(appDataDirProvider.future);
    final subs = _ref
        .read(pluginSubscriptionsProvider)
        .map((s) => s.toJson())
        .toList();
    if (sources.isEmpty) {
      if (subs.isEmpty) return;
      await _action('plugin_sync_upload_one', {
        'user_id': _ciyuanxiId,
        'plugin': <String, dynamic>{},
        'is_first': true,
        'subscriptions': subs,
      });
      return;
    }
    var first = true;
    for (final p in sources) {
      try {
        final scriptPath = '$dir/plugins/${p.id}.js';
        // 链接型插件（导入来源为 http(s) URL）只同步链接元数据，script
        // 留空不传本体（对齐桌面端）；仅本地文件导入的插件同步脚本本体
        final isLinkOnly = _isHttpUrl(p.sourceUrl) || _isHttpUrl(p.filePath);
        var script = '';
        if (!isLinkOnly) {
          script = await rust.readPluginFile(path: scriptPath);
          if (script.trim().isEmpty) continue;
        }
        final plugin = <String, dynamic>{
          'id': p.id,
          'name': p.name,
          'version': p.version,
          'author': p.author,
          'description': p.description,
          'enabled': p.enabled,
          'sources': p.sources,
          'filePath': scriptPath,
          'sourceUrl': p.sourceUrl,
          'sortOrder': p.sortOrder,
          'script': isLinkOnly ? '' : _encodeRevBase64(script),
          'scriptEncoded': !isLinkOnly,
        };
        // 用户变量加密上传（与桌面/移动同步协议一致）
        final ciyuanxiId = _ciyuanxiId;
        if (ciyuanxiId != null && ciyuanxiId.isNotEmpty) {
          final userVars = await _ref
              .read(pluginUserVarValuesProvider.notifier)
              .valuesOf(p.id);
          if (userVars.isNotEmpty) {
            final block = PluginUserVarCrypto.encrypt(ciyuanxiId, userVars);
            if (block != null) plugin['userVariablesEncrypted'] = block;
          }
        }
        await _action('plugin_sync_upload_one', {
          'user_id': _ciyuanxiId,
          'plugin': plugin,
          'is_first': first,
          'subscriptions': subs,
        });
        first = false;
      } catch (e) {
        AppLog.warn('sync', '上传插件到云端失败: $e');
      }
    }
  }

  // ─── 歌单（只读下载）────────────────────────────────────

  Future<void> _syncPlaylistsDownload() async {
    final data = await _action('file_sync_download', {'user_id': _ciyuanxiId});
    final cloud = ((data['playlists'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    final playlists = <CloudPlaylist>[];
    for (final pl in cloud) {
      final songs = ((pl['songs'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => CloudSong.fromJson(e.cast<String, dynamic>()))
          .toList();
      final deleted = ((pl['deletedSongPaths'] as List?) ?? const [])
          .whereType<String>()
          .toSet();
      final visible = songs
          .where((s) => s.path.isNotEmpty && !deleted.contains(s.path))
          .toList();
      if (visible.isEmpty) continue;
      final raw = pl['sourceRaw'];
      playlists.add(
        CloudPlaylist(
          cloudId: (pl['cloudId'] ?? pl['id'] ?? '').toString(),
          name: (pl['name'] ?? tr('未命名歌单')).toString(),
          songs: visible,
          sourcePluginId: (pl['sourcePluginId'] as String?)?.isNotEmpty == true
              ? pl['sourcePluginId'] as String
              : null,
          sourceUrl: (pl['sourceUrl'] as String?)?.isNotEmpty == true
              ? pl['sourceUrl'] as String
              : null,
          sourceRaw: raw is Map ? raw.cast<String, dynamic>() : null,
        ),
      );
    }
    await CloudPlaylistStore.saveAll(playlists);
  }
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
