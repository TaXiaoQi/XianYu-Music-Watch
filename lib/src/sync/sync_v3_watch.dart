/// Watch Sync V3 账号服务器记录级增量同步编排（复用 Core `SyncV3Engine`）。
/// 只在本端已登录弦予账号（有 token/ciyuanxiId）时由 SyncNotifier 触发；
/// 是账号同步的唯一主链路（旧 V2 快照拉推已移除），不影响蓝牙/云中继
/// phone link 链路与收听统计上报。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_client_shared/sync_v3_engine.dart';

import '../auth/auth_provider.dart';
import '../cloud/cloud_credentials_store.dart';
import '../core/application_logger.dart';
import '../core/json_parse.dart';
import '../core/settings.dart';
import '../favorites/favorites_provider.dart';
import '../plugin/plugin_provider.dart';
import '../plugin/plugin_subscriptions.dart';
import '../plugin/plugin_update_tombstones.dart';
import 'playlist_store.dart';
import 'settings_sync.dart';
import 'sync_v3_models.dart';

const _stateKey = 'watch_sync_v3_state_v1';
const _snapshotKey = 'watch_sync_v3_snapshot_v1';
const _deviceKey = 'watch_sync_v3_device_id';

String _snapKey(String domain, String id) => '$domain\u001f$id';

String _md5List(String s) => watchV3Md5Hex(s);

String _encodeRev(String s) =>
    String.fromCharCodes(base64Encode(utf8.encode(s)).codeUnits.reversed);

String _decodeRev(String s) =>
    utf8.decode(base64Decode(String.fromCharCodes(s.codeUnits.reversed)));

bool _isHttpUrl(String s) =>
    RegExp(r'^https?://', caseSensitive: false).hasMatch(s);

Future<String> _ensureDeviceId(SharedPreferences prefs) async {
  final existing = prefs.getString(_deviceKey);
  if (existing != null && existing.isNotEmpty) return existing;
  final legacy = prefs.getString('deviceId');
  final rand = Random.secure();
  final raw = List<int>.generate(16, (_) => rand.nextInt(256));
  final digest = watchV3Md5Hex('${legacy ?? ''}:${base64Encode(raw)}');
  final id = 'watch_${digest.substring(0, 24)}';
  await prefs.setString(_deviceKey, id);
  return id;
}

SyncV3LocalState _loadState(SharedPreferences prefs) {
  final raw = prefs.getString(_stateKey);
  if (raw == null || raw.isEmpty) return SyncV3LocalState();
  try {
    return SyncV3LocalState.fromJson(jsonDecode(raw));
  } catch (e) {
    AppLog.warn('sync', 'V3 本地状态解析失败，重置游标: $e');
    return SyncV3LocalState();
  }
}

Map<String, String> _loadSnapshot(SharedPreferences prefs) {
  final raw = prefs.getString(_snapshotKey);
  final out = <String, String>{};
  if (raw == null || raw.isEmpty) return out;
  try {
    final m = asJsonMapOrNull(jsonDecode(raw));
    m?.forEach((k, v) {
      if (v is String) out[k] = v;
    });
  } catch (e) {
    AppLog.warn('sync', 'V3 快照解析失败: $e');
  }
  return out;
}

/// 收集本地各域当前待比对 payload：domain -> {recordId: payload}。
/// [withPlugins] 为 false 时跳过插件脚本读取（不用于插件域推送/快照）。
Future<Map<String, Map<String, Map<String, dynamic>>>> _collectLocal(
  Ref ref, {
  required String userId,
  bool withPlugins = true,
}) async {
  final favs = {
    for (final e in ref.read(favoritesProvider).entries)
      watchFavoriteV3RecordId(e.path, e.title, e.artist):
          watchFavoriteV3Payload(e),
  };

  final settingsMap = <String, Map<String, dynamic>>{};
  final localSettings = await ref.read(settingsProvider.future);
  final common = watchCommonToSyncMap(localSettings);
  for (final key in kCommonSettingKeys) {
    // settings 域 payload 直接存原值（与 Mobile/Desktop 约定一致），
    // 这里外层 map 统一用 {'v': value} 仅为本地 diff 包装，推送时取原值
    settingsMap[key] = {'v': common[key]};
  }

  final playlists = <String, Map<String, dynamic>>{};
  final playlistSongs = <String, Map<String, dynamic>>{};
  for (final p in await CloudPlaylistStore.loadAll()) {
    if (p.cloudId.isNotEmpty) {
      playlists[p.cloudId] = watchPlaylistV3Meta(p);
    }
    for (var i = 0; i < p.songs.length; i++) {
      final s = p.songs[i];
      final hash = watchPlaylistSongHash(s);
      final rid = watchPlaylistSongV3RecordId(p.cloudId, hash);
      playlistSongs[rid] = watchPlaylistSongV3Payload(p.cloudId, i, s);
    }
  }

  final subs = <String, Map<String, dynamic>>{
    for (final s in ref.read(pluginSubscriptionsProvider))
      if (s.url.isNotEmpty) watchSubscriptionV3RecordId(s.url): s.toJson(),
  };

  final plugins = <String, Map<String, dynamic>>{};
  if (withPlugins) {
    try {
      final engine = await ref.read(pluginEngineProvider.future);
      for (final p in await engine.store.loadSources()) {
        final isLink = _isHttpUrl(p.sourceUrl) || _isHttpUrl(p.filePath);
        var script = '';
        if (!isLink) {
          script = await engine.store.readScript(p.id) ?? '';
        }
        plugins[p.id] = {
          'id': p.id,
          'name': p.name,
          'version': p.version,
          'author': p.author,
          'description': p.description,
          'enabled': p.enabled,
          'sources': p.sources,
          'sourceUrl': p.sourceUrl,
          'sortOrder': p.sortOrder,
          'script': isLink || script.isEmpty ? '' : _encodeRev(script),
          'scriptEncoded': !isLink && script.isNotEmpty,
        };
      }
    } catch (e) {
      AppLog.warn('sync', 'V3 收集本地插件失败（本轮跳过插件域）: $e');
    }
  }

  final cloudCreds = <String, Map<String, dynamic>>{};
  final store = CloudCredentialsStore.instance;
  await store.ensureLoaded();
  if (store.needsUpload) {
    final sealed = await store.exportForSync(userId);
    if (sealed != null && sealed.isNotEmpty) {
      cloudCreds['default'] = {'sealed': sealed};
    }
  }

  return {
    SyncV3Domain.favorites: favs,
    SyncV3Domain.settings: settingsMap,
    SyncV3Domain.playlists: playlists,
    SyncV3Domain.playlistSongs: playlistSongs,
    SyncV3Domain.subscriptions: subs,
    if (withPlugins) SyncV3Domain.plugins: plugins,
    SyncV3Domain.cloudCreds: cloudCreds,
  };
}

Map<String, String> _hashSnapshotOf(
  Map<String, Map<String, Map<String, dynamic>>> local, {
  bool includeCloudCreds = false,
}) {
  final out = <String, String>{};
  local.forEach((domain, items) {
    if (domain == SyncV3Domain.cloudCreds && !includeCloudCreds) return;
    items.forEach((id, payload) {
      out[_snapKey(domain, id)] = watchV3PayloadHash(payload);
    });
  });
  return out;
}

/// 执行一轮 Watch Sync V3（本地 diff 入 outbox → push → manifest/pull → 写本地）。
Future<void> runWatchV3Sync(Ref ref) async {
  final userId = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
  if (userId.isEmpty) return;
  if (!ref.read(authProvider).isLoggedIn) return;

  final prefs = await SharedPreferences.getInstance();
  final deviceId = await _ensureDeviceId(prefs);
  final state = _loadState(prefs);
  final syncedMap = _loadSnapshot(prefs);
  final localBefore = await _collectLocal(ref, userId: userId);

  final engine = SyncV3Engine(
    state: state,
    request: (action, body) async {
      final merged = <String, dynamic>{
        'user_id': userId,
        ...Map<String, dynamic>.from(body),
      };
      return ref.read(authProvider.notifier).requestAction(action, merged);
    },
  );

  // 1) 本地差异 → outbox（确定性 mutation_id，幂等；冲突 rebase 后复用原 id 重推）
  var seq = 0;
  localBefore.forEach((domain, items) {
    for (final entry in items.entries) {
      final hash = watchV3PayloadHash(entry.value);
      final sKey = _snapKey(domain, entry.key);
      if (domain == SyncV3Domain.cloudCreds || syncedMap[sKey] != hash) {
        engine.stageMutation(
          mutationId: _md5List(
            'w|$domain|${entry.key}|${state.revOf(domain, entry.key)}|$hash',
          ).substring(0, 48),
          domain: domain,
          recordId: entry.key,
          op: 'upsert',
          payload: domain == SyncV3Domain.settings
              ? entry.value['v']
              : entry.value,
        );
        seq++;
      }
    }
    // 删除对比仅针对非凭据/非追加型曲目：playlist_songs 本地移除已同步项才推 delete
    for (final key in syncedMap.keys) {
      final prefix = '$domain\u001f';
      if (!key.startsWith(prefix)) continue;
      final id = key.substring(prefix.length);
      if (!items.containsKey(id)) {
        engine.stageMutation(
          mutationId: _md5List(
            'wd|$domain|$id|${state.revOf(domain, id)}',
          ).substring(0, 48),
          domain: domain,
          recordId: id,
          op: 'delete',
        );
        seq++;
      }
    }
  });

  final outcome = await engine.syncOnce(
    userId: userId,
    deviceId: deviceId,
    maxPushBatches: 8,
    pullLimit: 200,
    onApplyRecords: (records) async {
      await _applyWatchV3Records(ref, userId, records);
    },
  );

  // 冲突处理：settings 冲突采纳服务端 current 值并移除本地对应 outbox 项；
  // 其余域保留引擎已 rebase 的 outbox，下一轮用新 base_rev 重推（不丢本地修改）。
  final dropOutboxIds = <String>{};
  for (final c in outcome.conflicts) {
    final cur = c.current;
    if (cur == null) continue;
    // 找到该冲突对应的 outbox 域
    final matched = state.outbox.items.where(
      (m) => m.mutationId == c.mutationId,
    );
    for (final m in matched) {
      if (m.domain == SyncV3Domain.settings) {
        dropOutboxIds.add(c.mutationId);
        final v = cur.payload;
        if (!cur.deleted && v != null) {
          await _applyOneSetting(ref, m.recordId, v);
        }
      }
    }
  }

  // 用过滤掉已采纳远端冲突项后的 outbox 重新持久化（避免下次把已采纳的
  // 本地旧设置再次推送覆盖服务端）
  final nextOutbox = SyncV3Outbox.fromJson([
    for (final m in state.outbox.items)
      if (!dropOutboxIds.contains(m.mutationId)) m.toJson(),
  ]);
  final persisted = SyncV3LocalState(
    cursors: state.cursors,
    recordRevs: state.recordRevs,
    outbox: nextOutbox,
  );
  await prefs.setString(_stateKey, jsonEncode(persisted.toJson()));
  final filtered = nextOutbox.toJson();

  if (filtered.isEmpty) {
    final localAfter = await _collectLocal(ref, userId: userId);
    await prefs.setString(
      _snapshotKey,
      jsonEncode(_hashSnapshotOf(localAfter, includeCloudCreds: true)),
    );
    if (state.outbox.items.every((m) => m.domain != SyncV3Domain.cloudCreds)) {
      await CloudCredentialsStore.instance.markSynced();
    }
  }
  AppLog.debug(
    'sync',
    'Sync V3 完成: staged=$seq pushBatches=${outcome.pushBatches} '
        'pulled=${outcome.pulledRecords.length} '
        'conflicts=${outcome.conflicts.length}',
  );
}

Future<void> _applyOneSetting(Ref ref, String key, Object? value) async {
  if (!kCommonSettingKeys.contains(key) || value == null) return;
  final current = await ref.read(settingsProvider.future);
  final next = applyWatchCommonSettings(current, {key: value});
  if (watchV3PayloadHash(watchCommonToSyncMap(next)[key]) !=
      watchV3PayloadHash(watchCommonToSyncMap(current)[key])) {
    await ref.read(settingsProvider.notifier).saveAll(next);
  }
}

Future<void> _applyWatchV3Records(
  Ref ref,
  String userId,
  List<SyncV3Record> records,
) async {
  if (records.isEmpty) return;
  // 先应用歌单元数据，再应用歌单曲目，避免首轮同批曲目找不到歌单
  const order = {
    SyncV3Domain.favorites: 0,
    SyncV3Domain.settings: 1,
    SyncV3Domain.plugins: 2,
    SyncV3Domain.subscriptions: 3,
    SyncV3Domain.playlists: 4,
    SyncV3Domain.playlistSongs: 5,
    SyncV3Domain.cloudCreds: 6,
  };
  final sorted = [...records]
    ..sort((a, b) => (order[a.domain] ?? 9).compareTo(order[b.domain] ?? 9));

  // ── 收藏 ──
  final favRecs = sorted.where((r) => r.domain == SyncV3Domain.favorites);
  for (final rec in favRecs) {
    try {
      final notifier = ref.read(favoritesProvider.notifier);
      final current = ref.read(favoritesProvider).entries;
      FavoriteEntry? existing;
      for (final e in current) {
        if (watchFavoriteV3RecordId(e.path, e.title, e.artist) ==
            rec.recordId) {
          existing = e;
          break;
        }
      }
      if (rec.deleted) {
        if (existing != null) await notifier.removeByPaths([existing.path]);
        continue;
      }
      final map = asJsonMapOrNull(rec.payload);
      if (map == null) continue;
      final parsed = watchFavoriteFromV3Payload(map);
      if (parsed == null) continue;
      if (existing != null) {
        if (watchV3PayloadHash(watchFavoriteV3Payload(existing)) ==
            watchV3PayloadHash(map)) {
          continue;
        }
        await notifier.removeByPaths([existing.path]);
      }
      await notifier.addIfAbsent(parsed);
    } catch (e) {
      AppLog.warn('sync', 'V3 应用收藏记录失败(${rec.recordId}): $e');
    }
  }

  // ── 设置（本地已在 outbox 排队的键视为本地未推修改，暂不覆盖）──
  final pendingSettingIds = <String>{};
  final prefs = await SharedPreferences.getInstance();
  for (final m in _loadState(prefs).outbox.items) {
    if (m.domain == SyncV3Domain.settings) pendingSettingIds.add(m.recordId);
  }
  final appliedSettingChanges = <String, dynamic>{};
  for (final rec in sorted.where((r) => r.domain == SyncV3Domain.settings)) {
    if (rec.deleted || rec.payload == null) continue;
    if (!kCommonSettingKeys.contains(rec.recordId)) continue;
    if (pendingSettingIds.contains(rec.recordId)) continue;
    appliedSettingChanges[rec.recordId] = rec.payload;
  }
  if (appliedSettingChanges.isNotEmpty) {
    try {
      final current = await ref.read(settingsProvider.future);
      final next = applyWatchCommonSettings(current, appliedSettingChanges);
      await ref.read(settingsProvider.notifier).saveAll(next);
    } catch (e) {
      AppLog.warn('sync', 'V3 应用设置失败: $e');
    }
  }

  // ── 插件与订阅 ──
  for (final rec in sorted.where((r) => r.domain == SyncV3Domain.plugins)) {
    try {
      await _applyOnePlugin(ref, rec);
    } catch (e) {
      AppLog.warn('sync', 'V3 应用插件失败(${rec.recordId}): $e');
    }
  }
  final subRemoveUrls = <String>[];
  final subAddMaps = <Map<String, dynamic>>[];
  for (final rec in sorted.where(
    (r) => r.domain == SyncV3Domain.subscriptions,
  )) {
    if (rec.deleted) {
      final local = ref.read(pluginSubscriptionsProvider);
      for (final s in local) {
        if (watchSubscriptionV3RecordId(s.url) == rec.recordId) {
          subRemoveUrls.add(s.url);
        }
      }
    } else {
      final map = asJsonMapOrNull(rec.payload);
      if (map != null && (jsonStringOrNull(map['url']) ?? '').isNotEmpty) {
        subAddMaps.add(map);
      }
    }
  }
  try {
    final notifier = ref.read(pluginSubscriptionsProvider.notifier);
    if (subRemoveUrls.isNotEmpty) await notifier.removeByUrls(subRemoveUrls);
    if (subAddMaps.isNotEmpty) await notifier.mergeFromCloud(subAddMaps);
  } catch (e) {
    AppLog.warn('sync', 'V3 应用订阅失败: $e');
  }

  // ── 歌单与歌单曲目（只补缺、不整单覆盖、不按缺失误删）──
  await _applyPlaylistV3Records(
    sorted
        .where(
          (r) =>
              r.domain == SyncV3Domain.playlists ||
              r.domain == SyncV3Domain.playlistSongs,
        )
        .toList(),
  );

  // ── 网盘凭据（密封串合并）──
  for (final rec in sorted.where((r) => r.domain == SyncV3Domain.cloudCreds)) {
    if (rec.deleted || rec.recordId != 'default') continue;
    final map = asJsonMapOrNull(rec.payload);
    final sealed = map == null ? null : jsonStringOrNull(map['sealed']);
    if (sealed == null || sealed.isEmpty) continue;
    try {
      await CloudCredentialsStore.instance.importFromSync(sealed, userId);
    } catch (e) {
      AppLog.warn('sync', 'V3 合并网盘凭据失败: $e');
    }
  }
}

Future<void> _applyOnePlugin(Ref ref, SyncV3Record rec) async {
  final manager = ref.read(pluginManagerProvider.notifier);
  final localIds = {
    for (final p in ref.read(pluginManagerProvider).sources) p.id: p,
  };
  if (rec.deleted) {
    if (localIds.containsKey(rec.recordId)) await manager.remove(rec.recordId);
    return;
  }
  final item = asJsonMapOrNull(rec.payload);
  if (item == null) return;
  final existing = localIds[rec.recordId];
  if (existing != null) {
    if (item['enabled'] is bool && item['enabled'] != existing.enabled) {
      await manager.toggleEnabled(existing.id);
    }
    return;
  }
  if (await PluginUpdateTombstones.contains(rec.recordId)) return;
  var script = jsonStringOrNull(item['script']) ?? '';
  if (item['scriptEncoded'] == true && script.isNotEmpty) {
    try {
      script = _decodeRev(script);
    } catch (e) {
      AppLog.warn('sync', 'V3 插件脚本解码失败(${rec.recordId}): $e');
      return;
    }
  }
  if (script.trim().isEmpty) {
    final src = jsonStringOrNull(item['sourceUrl']) ?? '';
    final fp = jsonStringOrNull(item['filePath']) ?? '';
    final link = _isHttpUrl(src) ? src : (_isHttpUrl(fp) ? fp : '');
    if (link.isEmpty) return;
    script = await fetchPluginScript(link) ?? '';
  }
  if (script.trim().isEmpty) return;
  final installed = await manager.installFromScript(
    script,
    nameOverride: jsonStringOrNull(item['name']),
    versionOverride: jsonStringOrNull(item['version']),
    sourceUrl: jsonStringOrNull(item['sourceUrl']) ?? '',
  );
  if (item['enabled'] == false && installed.enabled) {
    await manager.toggleEnabled(installed.id);
  }
}

Future<void> _applyPlaylistV3Records(List<SyncV3Record> recs) async {
  if (recs.isEmpty) return;
  final all = await CloudPlaylistStore.loadAll();
  var dirty = false;

  for (final rec in recs.where((r) => r.domain == SyncV3Domain.playlists)) {
    final idx = all.indexWhere((p) => p.cloudId == rec.recordId);
    if (rec.deleted) {
      if (idx >= 0) {
        all.removeAt(idx);
        dirty = true;
      }
      continue;
    }
    final m = asJsonMapOrNull(rec.payload);
    if (m == null) continue;
    final name = jsonStringOrNull(m['name']) ?? '未命名歌单';
    if (idx >= 0) {
      all[idx] = CloudPlaylist(
        cloudId: rec.recordId,
        name: name,
        songs: all[idx].songs,
        sourcePluginId:
            jsonStringOrNull(m['sourcePluginId']) ?? all[idx].sourcePluginId,
        sourceUrl: jsonStringOrNull(m['sourceUrl']) ?? all[idx].sourceUrl,
        sourceRaw: asJsonMapOrNull(m['sourceRaw']) ?? all[idx].sourceRaw,
      );
      dirty = true;
    } else {
      all.add(
        CloudPlaylist(
          cloudId: rec.recordId,
          name: name,
          songs: const [],
          sourcePluginId: jsonStringOrNull(m['sourcePluginId']),
          sourceUrl: jsonStringOrNull(m['sourceUrl']),
          sourceRaw: asJsonMapOrNull(m['sourceRaw']),
        ),
      );
      dirty = true;
    }
  }

  for (final rec in recs.where((r) => r.domain == SyncV3Domain.playlistSongs)) {
    final m = asJsonMapOrNull(rec.payload);
    final cid = m == null ? '' : (jsonStringOrNull(m['playlist']) ?? '');
    if (rec.deleted) {
      final songHash = watchPlaylistSongHashFromRecordId(rec.recordId);
      // tombstone 只删对应 songHash；老格式 rid 无法解析 hash 时跳过不误删
      if (songHash == null || songHash.isEmpty) continue;
      final targetCid = cid.isNotEmpty
          ? cid
          : (rec.recordId.length > 3
                ? rec.recordId.substring(
                    3,
                    rec.recordId.length - songHash.length - 1,
                  )
                : '');
      final idx = all.indexWhere((p) => p.cloudId == targetCid);
      if (idx < 0) continue;
      final kept = all[idx].songs
          .where((s) => watchPlaylistSongHash(s) != songHash)
          .toList();
      if (kept.length != all[idx].songs.length) {
        all[idx] = all[idx].copyWith(songs: kept);
        dirty = true;
      }
      continue;
    }
    if (m == null) continue;
    final song = watchCloudSongFromV3(m['song']);
    if (song == null || cid.isEmpty) continue;
    final hash =
        jsonStringOrNull(asJsonMapOrNull(m['song'])?['song_hash']) ??
        watchPlaylistSongHash(song);
    var idx = all.indexWhere((p) => p.cloudId == cid);
    if (idx < 0) {
      all.add(CloudPlaylist(cloudId: cid, name: cid, songs: const []));
      idx = all.length - 1;
      dirty = true;
    }
    final songs = [...all[idx].songs];
    final dup = songs.any(
      (s) =>
          watchPlaylistSongHash(s) == hash ||
          (song.path.isNotEmpty && s.path == song.path),
    );
    if (dup) continue;
    final pos = jsonNumOrNull(m['pos'])?.toInt() ?? songs.length;
    songs.insert(pos.clamp(0, songs.length), song);
    all[idx] = all[idx].copyWith(songs: songs);
    dirty = true;
  }

  if (dirty) {
    try {
      await CloudPlaylistStore.saveAll(all);
    } catch (e) {
      AppLog.warn('sync', 'V3 保存歌单失败: $e');
    }
  }
}
