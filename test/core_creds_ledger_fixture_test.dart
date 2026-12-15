// Core 防漂移同步测试：腕上端网盘凭据账本（cloud_credentials_store /
// sync_provider 网盘凭据域）vs Core 生成的 fixture
// （test/fixtures/core/creds_ledger_vectors.json）。Core 单点：
// XianYu-Music-Core src/cloud/creds_ledger.rs。
// Watch 现状为 v1 并集合并消费方（无 __ts__ 双钟与 LWW）——
// fixture 锁 schema/常量，分叉见 fixture known_divergences。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/core/$name');
  if (!file.existsSync()) {
    file = File('fixtures/core/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final fixture = loadFixture('creds_ledger_vectors.json');

void main() {
  group('腕上端凭据账本与 Core fixture 一致（creds_ledger_vectors.json）', () {
    test('常量单点：防抖 3s / 密封前缀 / 保留键与 Watch 源码锁一致', () {
      expect(fixture['constants']['upload_debounce_secs'], 3);
      expect(fixture['constants']['seal_prefix'], 'xy1:');
      expect((fixture['constants']['reserved_keys'] as List).cast<String>(),
          ['__ts__', '__fsel__', '__fnames__']);
      final store = File('lib/src/cloud/cloud_credentials_store.dart').readAsStringSync();
      expect(store, contains("const String _kCloudSealPrefix = 'xy1:';"));
      expect(store, contains("const String _kFolderSelSyncKey = '__fsel__';"));
      expect(store, contains("const String _kFolderNamesSyncKey = '__fnames__';"));
      // Watch sync_provider 网盘凭据域防抖 3s
      final sync = File('lib/src/sync/sync_provider.dart').readAsStringSync();
      expect(sync, contains('Duration(seconds: 3)'));
      expect(sync, contains('防抖 3s'));
    });

    test('遗留兜底账号 ID 判定向量：12 位小写 hex', () {
      final store = File('lib/src/cloud/cloud_credentials_store.dart').readAsStringSync();
      expect(store, contains(r"RegExp(r'^[0-9a-f]{12}$')"));
      for (final v in fixture['legacy_id_vectors'] as List) {
        final id = v['account_id'] as String;
        expect(RegExp(r'^[0-9a-f]{12}$').hasMatch(id), v['expected'] as bool,
            reason: 'id=$id');
      }
    });

    test('并集合并源码锁：accountId upsert + __fsel__/__fnames__ 并集', () {
      final store = File('lib/src/cloud/cloud_credentials_store.dart').readAsStringSync();
      expect(store, contains('indexWhere((x) => x.accountId == a.accountId)'));
      expect(store, contains('mergePaths(sel)'));
      expect(store, contains('mergeNames(names)'));
    });

    test('已知分叉记录：Watch 仍为 v1 并集合并（无 __ts__ 双钟/LWW）', () {
      expect(
        (fixture['known_divergences'] as List).cast<String>(),
        anyElement(contains('腕上端')),
      );
      // Watch exportForSync 不携带 __ts__（v1 串）
      final store = File('lib/src/cloud/cloud_credentials_store.dart').readAsStringSync();
      expect(store, isNot(contains('__ts__')));
    });
  });
}
