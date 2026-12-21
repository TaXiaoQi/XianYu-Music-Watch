// Core 防漂移同步测试：Watch 链接型插件 http 源判定（_isHttpUrl）
// vs Core 生成的 fixture（test/fixtures/sync_fingerprint.json）。
// Watch 侧无 contentHash 实现（上传不做增量跳过），仅锁 http 源判定；
// 期望值由桌面 TS 实现现算写入，Core/桌面/Mobile 消费同一份文件。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_watch/src/sync/sync_provider.dart';

Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/$name');
  if (!file.existsSync()) {
    file = File('fixtures/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final fixture = loadFixture('sync_fingerprint.json');

void main() {
  group('Watch pluginHasHttpSource 与 Core fixture 一致', () {
    test('http 源判定向量逐条一致（大小写不敏感、不 trim）', () {
      final vectors = (fixture['http_source_vectors'] as List)
          .cast<Map<String, dynamic>>();
      for (final v in vectors) {
        expect(
          pluginHasHttpSourceForTest(
            v['sourceUrl'] as String,
            v['filePath'] as String,
          ),
          v['expected'] as bool,
          reason: 'sourceUrl=${v['sourceUrl']} filePath=${v['filePath']}',
        );
      }
    });
  });
}
