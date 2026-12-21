part of 'sync_provider.dart';

extension _SyncSettings on SyncNotifier {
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
}
