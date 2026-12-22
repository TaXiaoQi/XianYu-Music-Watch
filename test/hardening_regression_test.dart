import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:encrypt/encrypt.dart' show AES, AESMode, Encrypter, IV, Key;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xianyu_watch/src/backup/watch_backup.dart';
import 'package:xianyu_watch/src/core/app_http.dart';
import 'package:xianyu_watch/src/core/json_parse.dart';
import 'package:xianyu_watch/src/core/safe_url.dart';
import 'package:xianyu_watch/src/core/secure_store.dart';
import 'package:xianyu_watch/src/core/settings.dart';
import 'package:xianyu_watch/src/sync/playlist_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('外部 URL 校验', () {
    test('parseSafeExternalUri 仅允许 http/https 且有 host', () {
      expect(
        parseSafeExternalUri('https://xianyumusic.cn/path')?.host,
        'xianyumusic.cn',
      );
      expect(parseSafeExternalUri('http://example.com')?.scheme, 'http');
      for (final bad in [
        '',
        'javascript:alert(1)',
        'intent://scan/#Intent;scheme=zxing;end',
        'file:///etc/passwd',
        'https:///no-host',
        'https://user@evil.example/',
        'https://example.com/\nnext',
        'ftp://example.com/a',
      ]) {
        expect(parseSafeExternalUri(bad), isNull, reason: '应拒绝 $bad');
      }
    });

    test('云中继仅允许 wss + 受信任主机/端口', () {
      expect(
        isTrustedCloudRelayUri(
          Uri.parse('wss://api.xianyumusic.cn/watch-relay'),
          trustedHost: 'api.xianyumusic.cn',
        ),
        isTrue,
      );
      for (final bad in [
        'ws://api.xianyumusic.cn/watch-relay',
        'wss://evil.example/watch-relay',
        'wss://api.xianyumusic.cn.evil.example/watch-relay',
        'wss://user@api.xianyumusic.cn/watch-relay',
        'wss://api.xianyumusic.cn:8443/watch-relay',
        'https://api.xianyumusic.cn/watch-relay',
      ]) {
        expect(
          isTrustedCloudRelayUri(
            Uri.parse(bad),
            trustedHost: 'api.xianyumusic.cn',
          ),
          isFalse,
          reason: '应拒绝 $bad',
        );
      }
      expect(
        isTrustedCloudRelayUri(
          Uri.parse('wss://relay.selfhosted.test:9443/watch-relay'),
          trustedHost: 'relay.selfhosted.test',
          trustedPort: 9443,
        ),
        isTrue,
      );
    });
  });

  group('appRequest 重定向安全', () {
    test('跨源重定向丢弃 Cookie/Authorization/自定义敏感头', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null; // flutter_test 默认 mock HttpClient 固定返回 400
      final realClient = HttpClient();
      final received = Completer<HttpHeaders>();
      final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(target.close);
      target.listen((req) async {
        if (!received.isCompleted) received.complete(req.headers);
        req.response.statusCode = 200;
        req.response.write('ok');
        await req.response.close();
      });
      final source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(source.close);
      source.listen((req) async {
        req.response.statusCode = 302;
        req.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${target.port}/landing',
        );
        await req.response.close();
      });
      addTearDown(() {
        realClient.close(force: true);
        HttpOverrides.global = prevOverrides;
      });
      final resp = await appRequest(
        'GET',
        Uri.parse('http://127.0.0.1:${source.port}/start'),
        allowPrivateHost: true,
        client: realClient,
        headers: {
          'Cookie': 'sid=secret',
          'Authorization': 'Bearer secret',
          'X-Sign': 'secret',
          'User-Agent': 'XianYuTest/1.0',
          'Accept': 'application/json',
        },
      );
      expect(resp.statusCode, 200);
      await resp.drain<void>();
      final headers = await received.future;
      expect(headers.value('cookie'), isNull);
      expect(headers.value('authorization'), isNull);
      expect(headers.value('x-sign'), isNull);
      expect(headers.value('user-agent'), 'XianYuTest/1.0');
      expect(headers.value('accept'), 'application/json');
    });

    test('跨源 307 携带请求体直接拒绝，不发出第二跳', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final realClient = HttpClient();
      var targetHit = false;
      final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(target.close);
      target.listen((req) async {
        targetHit = true;
        req.response.statusCode = 200;
        await req.response.close();
      });
      final source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(source.close);
      source.listen((req) async {
        req.response.statusCode = 307;
        req.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${target.port}/steal',
        );
        await req.response.close();
      });
      addTearDown(() {
        realClient.close(force: true);
        HttpOverrides.global = prevOverrides;
      });
      await expectLater(
        appRequest(
          'POST',
          Uri.parse('http://127.0.0.1:${source.port}/submit'),
          allowPrivateHost: true,
          client: realClient,
          body: 'token=secret',
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        ),
        throwsA(isA<HttpException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(targetHit, isFalse);
    });
  });

  group('本地文本密封', () {
    test('新写入为 AES-256-GCM(xy2:)，解封往返且篡改可检测', () {
      final key = Key.fromSecureRandom(32);
      final sealed = sealTextWithKey('{"token":"abc"}', key);
      expect(sealed.startsWith('xy2:'), isTrue);
      expect(unsealTextWithKey(sealed, key), '{"token":"abc"}');

      // 篡改密文中的一位（base64 内容区）
      final parts = sealed.substring(4).split(':');
      expect(parts.length, 2);
      final cipher = parts[1];
      final idx = cipher.length ~/ 2;
      final flipped = cipher[idx] == 'A' ? 'B' : 'A';
      final tampered =
          'xy2:${parts[0]}:'
          '${cipher.substring(0, idx)}$flipped${cipher.substring(idx + 1)}';
      expect(unsealTextWithKey(tampered, key), isNull);
    });

    test('历史 xy1: CBC 密文仍可读取（兼容迁移）', () {
      final key = Key.fromSecureRandom(32);
      final iv = IV.fromSecureRandom(16);
      final cipher = Encrypter(
        AES(key, mode: AESMode.cbc),
      ).encrypt('legacy-ok', iv: iv);
      final legacy = 'xy1:${iv.base64}:${cipher.base64}';
      expect(unsealTextWithKey(legacy, key), 'legacy-ok');
    });
  });

  group('JSON 容错读取', () {
    test('类型不符时返回 null/空集合而不是抛异常', () {
      expect(jsonStringOrNull(123), isNull);
      expect(jsonIntOrNull('42'), 42);
      expect(jsonDoubleOrNull('1.5'), 1.5);
      expect(jsonBoolOrNull('true'), isTrue);
      expect(jsonListOrNull('x'), isNull);
      expect(jsonMapOrNull([]), isNull);
      expect(jsonStringList([1, 'a', null]), ['a']);
      expect(
        jsonMapList([
          'x',
          {'a': 1},
        ]),
        [
          {'a': 1},
        ],
      );
      expect(jsonStringMapOrNull({'a': 1}), {'a': '1'});
    });
  });

  group('备份恢复鲁棒性', () {
    test('缺失 cloudId 的歌单导入后获唯一 ID，resolveIndex 不串歌单', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final svc = container.read(watchBackupProvider);
      final backup = jsonEncode({
        'schema': 'xianyu-music.app-backup',
        'version': 2,
        'platform': 'watch',
        'data': {
          'playlists': [
            {
              'name': '歌单一',
              'songs': [
                {'path': '/a.flac', 'title': 'A'},
              ],
            },
            {
              'name': '歌单二',
              'songs': [
                {'path': '/b.flac', 'title': 'B'},
              ],
            },
          ],
        },
      });
      final r = await svc.importJson(backup);
      expect(r['playlists'], 2);
      final stored = await CloudPlaylistStore.loadAll();
      expect(stored.length, 2);
      expect(stored[0].cloudId, isNotEmpty);
      expect(stored[1].cloudId, isNotEmpty);
      expect(stored[0].cloudId, isNot(stored[1].cloudId));

      final updated = stored[1].copyWith(
        songs: [
          ...stored[1].songs,
          const CloudSong(path: '/c.flac', title: 'C'),
        ],
      );
      final idx = CloudPlaylistStore.resolveIndex(stored, updated);
      expect(idx, 1);
    });

    test('恢复设置越界值被 clamp/归一化', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);
      final svc = container.read(watchBackupProvider);
      final backup = jsonEncode({
        'schema': 'xianyu-music.app-backup',
        'version': 2,
        'platform': 'watch',
        'data': {
          'settings': {
            'watch': {
              'volume': 9.0,
              'playMode': 99,
              'playbackSpeed': 99.0,
              'libraryMinDurationSeconds': -5,
              'libraryMinFileSizeMb': -1.0,
              'scanFormats': ['mp3', 'evil', 123],
              'onlineFailureBehavior': 'unknown',
              'streamCacheSizeMB': 999999,
              'lyricFontSize': 99,
              'lyricOffsetMs': -999,
              'language': 'xx',
              'hubEntryOrder': ['settings', 'not-exist', 'settings', 'search'],
            },
          },
        },
      });
      final r = await svc.importJson(backup);
      expect(r['settings'], 1);
      final s = container.read(settingsProvider).valueOrNull;
      expect(s, isNotNull);
      expect(s!.volume, 1.0);
      expect(s.playMode, 2);
      expect(s.playbackSpeed, 3.0);
      expect(s.libraryMinDurationSeconds, 0);
      expect(s.libraryMinFileSizeMb, 0.0);
      expect(s.scanFormats, ['mp3']);
      expect(s.onlineFailureBehavior, 'autoswitch');
      expect(s.streamCacheSizeMB, 2000);
      expect(s.lyricFontSize, 3);
      expect(s.lyricOffsetMs, -100);
      expect(s.language, 'system');
      expect(s.hubEntryOrder.first, 'settings');
      expect(s.hubEntryOrder.toSet().length, s.hubEntryOrder.length);
      expect(s.hubEntryOrder.contains('not-exist'), isFalse);
    });
  });
}
