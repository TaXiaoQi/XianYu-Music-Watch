import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_client_shared/sync_v3_engine.dart';
import 'package:xianyu_watch/src/favorites/favorites_provider.dart';
import 'package:xianyu_watch/src/sync/playlist_store.dart';
import 'package:xianyu_watch/src/sync/sync_v3_models.dart';

String expectedMd5(String s) => md5.convert(utf8.encode(s)).toString();

void main() {
  group('Watch Sync V3 收藏契约', () {
    test('在线收藏 record_id = fav_ + md5(path)', () {
      const path = 'lx://kw/12345';
      expect(
        watchFavoriteV3RecordId(path, '歌名', '歌手'),
        'fav_${expectedMd5(path)}',
      );
      for (final prefix in ['plugin://', 'http://', 'https://', 'remote://']) {
        final p = '${prefix}abc';
        expect(watchFavoriteV3RecordId(p, 't', 'a'), 'fav_${expectedMd5(p)}');
      }
    });

    test('本地收藏 record_id 按 trim 后 title|artist|local', () {
      final id = watchFavoriteV3RecordId('/music/a.mp3', ' 晴天 ', ' 周杰伦 ');
      expect(id, 'fav_${expectedMd5('晴天|周杰伦|local')}');
    });

    test('收藏 payload 字段齐全且可往返解析', () {
      const entry = FavoriteEntry(
        path: 'lx://wy/999',
        title: '测试歌',
        artist: '歌手A',
        album: '专辑B',
        durationMs: 245000,
        coverUrl: 'https://img.example.com/c.jpg',
        onlineSongJson: '{"id":1}',
        onlineQuality: 'flac',
        onlineInfoJson: '{"source":"wy"}',
        addedAt: 1700000000000,
      );
      final payload = watchFavoriteV3Payload(entry);
      expect(payload['name'], '测试歌');
      expect(payload['duration'], 245000);
      expect(payload['addedAt'], 1700000000000);
      final restored = watchFavoriteFromV3Payload(payload);
      expect(restored, isNotNull);
      expect(restored!.path, entry.path);
      expect(restored.durationMs, 245000);
      expect(restored.onlineQuality, 'flac');
      expect(
        watchFavoriteV3RecordId(restored.path, restored.title, restored.artist),
        watchFavoriteV3RecordId(entry.path, entry.title, entry.artist),
      );
      expect(watchFavoriteFromV3Payload({'title': '无path'}), isNull);
    });
  });

  group('Watch Sync V3 歌单/曲目契约', () {
    const song = CloudSong(
      path: 'lx://kg/abc123',
      title: 'Track',
      artist: 'Singer',
      durationSec: 215,
      source: 'kg',
    );

    test('歌单 meta payload 不含 songs', () {
      const pl = CloudPlaylist(
        cloudId: 'cid_1',
        name: '我的歌单',
        songs: [song],
        sourceUrl: 'https://music.example.com/playlist/1',
      );
      final meta = watchPlaylistV3Meta(pl);
      expect(meta.containsKey('songs'), isFalse);
      expect(meta['cloudId'], 'cid_1');
      expect(meta['name'], '我的歌单');
    });

    test('playlist_songs record_id 与 songHash 对齐 Core md5 口径', () {
      final hash = watchPlaylistSongHash(song);
      expect(hash, expectedMd5('lx://kg/abc123'));
      const local = CloudSong(path: '/data/a.mp3', title: 'N', artist: 'A');
      expect(watchPlaylistSongHash(local), expectedMd5('N|A|local'));

      final rid = watchPlaylistSongV3RecordId('cid_1', hash);
      expect(rid, 'ps:cid_1:$hash');
      expect(watchPlaylistSongHashFromRecordId(rid), hash);
    });

    test('超长 playlistCloudId 的 record_id 截断到 191', () {
      final longCid = 'c' * 250;
      final rid = watchPlaylistSongV3RecordId(longCid, 'a' * 32);
      expect(rid.length, 191);
      expect(rid, 'ps:${'c' * 188}');
      expect(watchPlaylistSongHashFromRecordId('legacy_ps_xxx'), isNull);
    });

    test('曲目 payload {playlist,pos,song} 往返 durationSec 不漂移', () {
      final payload = watchPlaylistSongV3Payload('cid_1', 3, song);
      expect(payload['playlist'], 'cid_1');
      expect(payload['pos'], 3);
      final songMap = payload['song'] as Map<String, dynamic>;
      expect(songMap['duration'], 215000);
      expect(songMap['song_hash'], watchPlaylistSongHash(song));
      final back = watchCloudSongFromV3(songMap);
      expect(back, isNotNull);
      expect(back!.durationSec, 215);
      expect(back.title, 'Track');
      expect(watchCloudSongFromV3({'title': 'x'}), isNull);
    });
  });

  group('订阅与 settings HLC', () {
    test('订阅 record_id = sub_ + md5(url)', () {
      const url = 'https://example.com/plugin.js';
      expect(watchSubscriptionV3RecordId(url), 'sub_${expectedMd5(url)}');
    });

    test('HLC 先比 ms 再比 deviceId 字典序', () {
      expect(
        watchSettingsV3LocalWins(
          localMs: 200,
          localDeviceId: 'a',
          remoteMs: 100,
          remoteDeviceId: 'z',
        ),
        isTrue,
      );
      expect(
        watchSettingsV3LocalWins(
          localMs: 100,
          localDeviceId: 'b',
          remoteMs: 100,
          remoteDeviceId: 'a',
        ),
        isTrue,
      );
      expect(
        watchSettingsV3LocalWins(
          localMs: 100,
          localDeviceId: 'a',
          remoteMs: 100,
          remoteDeviceId: 'a',
        ),
        isFalse,
      );
    });
  });

  group('SyncV3Engine 与收藏映射联调', () {
    test('本地新增收藏推送后用服务端记录应用到另一端', () async {
      final serverRecords = <String, Map<String, Object?>>{};
      var seq = 0;
      Future<Map<String, Object?>?> fakeRequest(
        String action,
        Map<String, Object?> body,
      ) async {
        if (action == 'sync_v3_push') {
          final results = <Map<String, Object?>>[];
          for (final m in body['mutations'] as List) {
            final mut = m as Map;
            final id = mut['id'] as String;
            final baseRev = (mut['base_rev'] as num).toInt();
            final curRev = serverRecords[id]?['rev'] as int? ?? 0;
            if (baseRev != curRev) {
              results.add({
                'mutation_id': mut['mutation_id'],
                'status': 'conflict',
                'current': {
                  'rev': curRev,
                  'deleted': serverRecords[id]?['deleted'] ?? false,
                  'payload': serverRecords[id]?['payload'],
                },
              });
              continue;
            }
            seq++;
            final rev = curRev + 1;
            final rec = {
              'domain': mut['domain'],
              'record_id': id,
              'seq': seq,
              'rev': rev,
              'deleted': mut['op'] == 'delete',
              'payload': mut['op'] == 'delete' ? null : mut['payload'],
            };
            serverRecords[id] = rec;
            results.add({
              'mutation_id': mut['mutation_id'],
              'status': 'applied',
              'rev': rev,
              'seq': seq,
              'current': rec,
            });
          }
          return {'results': results};
        }
        if (action == 'sync_v3_manifest') {
          return {
            'domains': {
              for (final e in serverRecords.values)
                e['domain'] as String: {'seq': seq},
            },
          };
        }
        if (action == 'sync_v3_pull') {
          final cursors = body['cursors'] as Map;
          final cur = (cursors['favorites'] as num?)?.toInt() ?? 0;
          final list = [
            for (final r in serverRecords.values)
              if (r['domain'] == 'favorites' && (r['seq'] as int) > cur) r,
          ];
          return {
            'records': list,
            'next_cursors': {
              'favorites': list.isEmpty ? cur : list.last['seq'],
            },
            'has_more': false,
          };
        }
        return {};
      }

      final stateA = SyncV3LocalState();
      final engineA = SyncV3Engine(state: stateA, request: fakeRequest);
      const entry = FavoriteEntry(
        path: 'lx://kw/42',
        title: '新歌',
        artist: '某人',
        album: '',
        addedAt: 1700000000123,
      );
      engineA.stageMutation(
        mutationId: 'm1',
        domain: SyncV3Domain.favorites,
        recordId: watchFavoriteV3RecordId(
          entry.path,
          entry.title,
          entry.artist,
        ),
        op: 'upsert',
        payload: watchFavoriteV3Payload(entry),
      );
      await engineA.syncOnce(userId: 'u1', deviceId: 'watch_a');
      expect(stateA.outbox.isEmpty, isTrue);
      expect(serverRecords, hasLength(1));

      final pulled = <SyncV3Record>[];
      final engineB = SyncV3Engine(
        state: SyncV3LocalState(),
        request: fakeRequest,
      );
      await engineB.syncOnce(
        userId: 'u1',
        deviceId: 'watch_b',
        onApplyRecords: (recs) async => pulled.addAll(recs),
      );
      expect(pulled, hasLength(1));
      final map = pulled.first.payload as Map<String, dynamic>;
      expect(watchFavoriteFromV3Payload(map)?.title, '新歌');
    });
  });
}
