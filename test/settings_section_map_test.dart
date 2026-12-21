// 设置键→分节映射 fixture 锁（Core settings_sync::section_affected 单点）。
//
// 数据流：Core settings_sync.rs → tests/core_fixtures.rs 生成
// settings_section_map.json → 腕上端拷贝 test/fixtures/core/；
// lib/src/sync/settings_section_map.generated.dart 由该 fixture 生成。
// 本测试锁定：生成常量 == fixture == settings_sync.dart 原表
// （kCommonSettingKeys，现为生成表的等值别名）。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:xianyu_watch/src/sync/settings_section_map.generated.dart';
import 'package:xianyu_watch/src/sync/settings_sync.dart'
    show kCommonSettingKeys;

Map<String, dynamic> loadFixture() {
  final raw = File(
    'test/fixtures/core/settings_section_map.json',
  ).readAsStringSync();
  return jsonDecode(raw) as Map<String, dynamic>;
}

List<String> strList(dynamic v) =>
    (v as List).map((e) => e.toString()).toList();

void main() {
  final fixture = loadFixture();

  test('生成常量与 fixture 一致：公共键/设备本地键/聚合清单', () {
    expect(kCoreCommonSettingKeys, strList(fixture['common_keys']));
    expect(kCoreDeviceLocalKeys, strList(fixture['device_local_keys']));
    expect(kCoreAudioSectionFields, strList(fixture['audio_section_fields']));
    expect(kCoreMobileExtrasFields, strList(fixture['mobile_extras_fields']));
  });

  test('全键向量一致：kCoreSectionAffected == fixture vectors', () {
    final vectors = <String, List<String>>{};
    for (final v in (fixture['vectors'] as List).cast<Map<String, dynamic>>()) {
      vectors[v['key'].toString()] = strList(v['sections']);
    }
    // 逐键比对（fixture 覆盖全量键）
    expect(kCoreSectionAffected.keys.length, vectors.keys.length);
    for (final entry in vectors.entries) {
      expect(
        kCoreSectionAffected[entry.key],
        entry.value,
        reason: '键 ${entry.key} 的分节映射与 fixture 漂移',
      );
    }
  });

  test('腕上端 kCommonSettingKeys（别名）逐键等值 == Core 表（防漂移）', () {
    expect(kCommonSettingKeys, kCoreCommonSettingKeys);
  });

  test('coreSectionAffected 语义抽样：identity / 聚合 / 重命名 / 设备本地', () {
    expect(coreSectionAffected('theme'), ['theme']);
    expect(coreSectionAffected('volume'), ['volume']);
    expect(coreSectionAffected('crossfadeEnabled'), ['audio']);
    expect(coreSectionAffected('lyricBlur'), ['mobileExtras']);
    expect(coreSectionAffected('onlineDefaultQuality'), ['onlineQuality']);
    expect(coreSectionAffected('upload'), isEmpty);
    expect(coreSectionAffected('lastTab'), isEmpty);
    // 未知键回落 identity
    expect(coreSectionAffected('__unknown__'), ['__unknown__']);
  });
}
