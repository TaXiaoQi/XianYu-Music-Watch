// Core 防漂移同步测试：Watch 插件同名替换护栏判定语义
// vs Core 生成的 fixture（test/fixtures/core/plugin_update_guard.json）。
// Watch 插件层仅维护 sortOrder/换 id 继承（plugin_provider.dart），护栏判定
// 语义与 Mobile/桌面同源；此处用本地镜像实现锁死决策分支，防止三端漂移。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/$name');
  if (!file.existsSync()) {
    file = File('fixtures/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final fixture = loadFixture('plugin_update_guard.json');

class GuardMeta {
  final String id;
  final String name;
  final String format;
  final String version;
  GuardMeta(this.id, this.name, this.format, this.version);

  factory GuardMeta.fromJson(Map<String, dynamic> j) => GuardMeta(
    j['id'] as String,
    j['name'] as String,
    j['format'] as String,
    j['version'] as String,
  );
}

// —— 同名替换护栏判定本地镜像（与 Core update_guard.rs / Mobile
//    installFromScript 护栏段一致；改这里须同步 Core） ——
int _compareVersionsFallback(String a, String b) {
  List<int> parse(String v) {
    final clean = v.trim().replaceFirst(RegExp(r'^[vV]\s*'), '');
    if (clean.isEmpty) return <int>[];
    return clean
        .split(RegExp(r'[.\-+_]'))
        .map((p) => int.tryParse(p) ?? 0)
        .toList();
  }

  final pa = parse(a);
  final pb = parse(b);
  final n = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < n; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

String guardDecision(GuardMeta? old, GuardMeta neu, bool skipVersionCheck) {
  if (old == null) return 'install';
  if (skipVersionCheck) {
    return neu.id == old.id ? 'silent_update' : 'replace_with_migration';
  }
  if (old.id == neu.id) return 'silent_update';
  if (old.format == neu.format) {
    final cmp = _compareVersionsFallback(
      neu.version.isEmpty ? '0' : neu.version,
      old.version.isEmpty ? '0' : old.version,
    );
    if (cmp <= 0) return 'reject';
  }
  return 'replace_with_migration';
}

void main() {
  group('Watch 同名替换护栏判定与 Core fixture 一致（plugin_update_guard.json）', () {
    test('护栏分支向量逐条一致', () {
      final vectors = (fixture['vectors'] as List).cast<Map<String, dynamic>>();
      for (final v in vectors) {
        final old = v['old'] == null
            ? null
            : GuardMeta.fromJson(
                Map<String, dynamic>.from(v['old'] as Map<String, dynamic>),
              );
        final neu = GuardMeta.fromJson(
          Map<String, dynamic>.from(v['new'] as Map<String, dynamic>),
        );
        expect(
          guardDecision(old, neu, v['skip_version_check'] as bool),
          v['expected'] as String,
          reason:
              '${old?.id ?? 'null'} → ${neu.id} '
              'skip=${v['skip_version_check']}',
        );
      }
    });
  });
}
