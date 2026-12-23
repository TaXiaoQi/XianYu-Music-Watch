// Core 防漂移同步测试：腕上端网盘凭据账本（cloud_credentials_store /
// sync_provider 网盘凭据域）vs Core 生成的 fixture
// （test/fixtures/core/creds_ledger_vectors.json）。Core 单点：
// XianYu-Music-Core src/cloud/creds_ledger.rs。
// Watch 已升级为 v2 消费方（__ts__ 双钟 LWW + needs_upload 门控），
// v1 旧格式串保留并集合并回退（读旧备份不炸）。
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
      final constants = fixture['constants'] as Map<String, dynamic>;
      expect(constants['upload_debounce_secs'], 3);
      expect(constants['seal_prefix'], 'xy1:');
      expect((constants['reserved_keys'] as List).cast<String>(), [
        '__ts__',
        '__fsel__',
        '__fnames__',
      ]);
      final store = File(
        'rust/core/packages/xianyu_client_shared/lib/cloud_credentials_store.dart',
      ).readAsStringSync();
      expect(store, contains("const String _kCloudSealPrefix = 'xy1:';"));
      expect(store, contains("const String _kFolderSelSyncKey = '__fsel__';"));
      expect(
        store,
        contains("const String _kFolderNamesSyncKey = '__fnames__';"),
      );
      // Watch sync_provider 网盘凭据域防抖 3s
      final sync = Directory('lib/src/sync')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.readAsStringSync())
          .join('\n');
      expect(sync, contains('Duration(seconds: 3)'));
      expect(sync, contains('防抖 3s'));
    });

    test('遗留兜底账号 ID 判定向量：12 位小写 hex', () {
      final store = File(
        'rust/core/packages/xianyu_client_shared/lib/cloud_credentials_store.dart',
      ).readAsStringSync();
      expect(store, contains(r"RegExp(r'^[0-9a-f]{12}$')"));
      final vectors = (fixture['legacy_id_vectors'] as List)
          .cast<Map<String, dynamic>>();
      for (final v in vectors) {
        final id = v['account_id'] as String;
        expect(
          RegExp(r'^[0-9a-f]{12}$').hasMatch(id),
          v['expected'] as bool,
          reason: 'id=$id',
        );
      }
    });

    test('v1 兼容回退源码锁： accountId upsert + __fsel__/__fnames__ 并集', () {
      final store = File(
        'rust/core/packages/xianyu_client_shared/lib/cloud_credentials_store.dart',
      ).readAsStringSync();
      expect(store, contains('indexWhere((x) => x.accountId == a.accountId)'));
      expect(store, contains('mergePaths(sel)'));
      expect(store, contains('mergeNames(names)'));
    });

    test('v2 正向源码锁：__ts__ 双钟 LWW + needs_upload + sync_meta', () {
      final store = File(
        'rust/core/packages/xianyu_client_shared/lib/cloud_credentials_store.dart',
      ).readAsStringSync();
      // 导出携带 __ts__（协议 v2）
      expect(store, contains("const String _kTsSyncKey = '__ts__';"));
      expect(store, contains('_kTsSyncKey: _changeAt'));
      // 双时钟落盘键对齐 Core SYNC_META_KEY
      expect(
        store,
        contains(
          'const String _kCloudSyncMetaKey = '
          "'xianyu.cloud.creds.sync_meta.v1';",
        ),
      );
      // needs_upload 判定：changeAt != null && changeAt != syncedAt
      expect(store, contains('_changeAt != null && _changeAt != _syncedAt'));
      // v2 LWW：本地较新跳过（cloudTs < changeAt），v2 整体替换 + 时钟对齐
      expect(store, contains('cloudTs < localChangeAt'));
      expect(store, contains('replaceAllPaths(sel)'));
      expect(
        RegExp(r'replaceAllNames\(\s*names,?\s*\)').hasMatch(store),
        isTrue,
      );
      expect(store, contains('alignSynced(cloudTs)'));
      // importFromSync 返回 (applied, changed) 记录
      expect(store, contains('({bool applied, bool changed})> importFromSync'));
      // sync 层上传门控 + 上传成功对齐
      final sync = Directory('lib/src/sync')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.readAsStringSync())
          .join('\n');
      expect(sync, contains('store.needsUpload'));
      expect(sync, contains('store.markSynced()'));
      // Watch 已对齐 v2：known_divergences 不再记录腕上端分叉
      for (final d in (fixture['known_divergences'] as List).cast<String>()) {
        expect(d, isNot(contains('腕上端')), reason: '分叉记录仍含腕上端: $d');
      }
    });
  });
}
