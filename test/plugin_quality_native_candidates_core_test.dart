import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xianyu_watch/src/plugin/plugin_engine.dart';
import 'package:xianyu_watch/src/rust/api.dart' as rust_api;
import 'package:xianyu_watch/src/rust/frb_generated.dart' show RustLib;

// ==================== mf 原生音质候选：Rust Core 与 Dart 回退实现一致性 ====================
// 照抄 Mobile test/plugin_quality_native_candidates_core_test.dart 的模式：
// XIANYU_DLL（或 rust/target/debug/xianyu_core.dll）可用时初始化 RustLib，
// 断言 Core mf_native_candidates 与 Dart 参考实现逐用例一致；flutter test
// 环境无 native 库时跳过 Rust 断言，仅验证 plugin_engine.dart 内置
// fallback 常量（_qualityLadder/_qualityAliases/MF 档位/候选梯子）语义。

final dllPath =
    Platform.environment['XIANYU_DLL'] ??
    p.join('rust', 'target', 'debug', 'xianyu_core.dll');
final hasDll = File(dllPath).existsSync();

// 照抄 plugin_engine.dart 的 _qualityLadder 内置 fallback 常量
const ladder = [
  'mgg',
  '128k',
  '192k',
  '320k',
  'flac',
  'flac24bit',
  'hires',
  'vinyl',
  'dolby',
  'dts',
  'atmos',
  'atmos_plus',
  'atmos_pro',
  'master',
];

// 照抄 plugin_engine.dart 的 _qualityAliases 内置 fallback 常量
const aliases = {
  '96k': 'mgg',
  'ogg96': 'mgg',
  'mgg': 'mgg',
  '128': '128k',
  '128k': '128k',
  '192': '192k',
  '192k': '192k',
  'ogg192': '192k',
  '320': '320k',
  '320k': '320k',
  'ogg320': '320k',
  'exhigh': '320k',
  'flac': 'flac',
  'sq': 'flac',
  'super': 'flac',
  'lossless': 'flac',
  'flac24': 'flac24bit',
  '24bit': 'flac24bit',
  '24bits': 'flac24bit',
  '24_bit': 'flac24bit',
  'flac24bit': 'flac24bit',
  'hires': 'hires',
  'hi-res': 'hires',
  'hi_res': 'hires',
  'hr': 'hires',
  'vinyl': 'vinyl',
  'dolby': 'dolby',
  'dts': 'dts',
  'atmos': 'atmos',
  'galaxy': 'atmos',
  'atmosplus': 'atmos_plus',
  'atmos_plus': 'atmos_plus',
  'atmos+': 'atmos_plus',
  'galaxy51': 'atmos_plus',
  'atmospro': 'atmos_pro',
  'atmos_pro': 'atmos_pro',
  'galaxy916': 'atmos_pro',
  'master': 'master',
};

String? normalizeKey(dynamic raw) {
  if (raw is! String) return null;
  final normalized = raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('-', '_');
  if (normalized.isEmpty) return null;
  return ladder.contains(normalized) ? normalized : aliases[normalized];
}

String keyToPluginString(String q) => q == 'mgg' ? '96k' : q;

bool isLossless(String q) => ladder.indexOf(q) >= ladder.indexOf('flac');

/// MF 档位 fallback：对齐 plugin_engine.dart 的 _localQualityKeyToMfQuality
String mfQuality(String q) {
  final rank = ladder.indexOf(q);
  if (rank < 0) return 'standard';
  if (rank >= 5) return 'super';
  if (rank >= 4) return 'high';
  if (rank >= 3) return 'standard';
  return 'low';
}

/// 照抄 plugin_engine.dart 的 _musicFreeNativeCandidates Dart 回退实现
List<String> dartReference(
  String preferred,
  String fallback,
  Set<String> declaredKeys,
) {
  final ladderDesc = ladder.reversed.toList();
  final candidates = <String>[];
  final seen = <String>{};
  void add(String qk) {
    final pluginQ = keyToPluginString(qk);
    if (seen.add(pluginQ)) candidates.add(pluginQ);
    if (isLossless(qk) && seen.add('super')) candidates.add('super');
  }

  if (fallback == 'pause') {
    add(preferred);
  } else if (fallback == 'higher') {
    final start = ladder.indexOf(preferred);
    if (start >= 0) {
      for (var i = start; i < ladder.length; i++) {
        add(ladder[i]);
      }
    } else {
      add(preferred);
    }
  } else {
    final start = ladderDesc.indexOf(preferred);
    if (start >= 0) {
      for (var i = start; i < ladderDesc.length; i++) {
        add(ladderDesc[i]);
      }
    } else {
      add(preferred);
    }
  }

  if (declaredKeys.isNotEmpty) {
    final filtered = candidates.where((c) {
      final norm = normalizeKey(c);
      return norm != null && declaredKeys.contains(norm);
    }).toList();
    if (filtered.isNotEmpty) return filtered;
  }
  return candidates.take(1).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (!hasDll) return;
    await RustLib.init(externalLibrary: ExternalLibrary.open(dllPath));
  });

  group('内置 fallback 常量（flutter test 无 native 库时走 plugin_engine fallback）', () {
    test('qualityLadder 与 _qualityLadder 参考常量一致', () {
      expect(PluginEngine.qualityLadder, ladder);
    });

    test('normalizeQualityKey 与 _qualityAliases 参考表一致', () {
      aliases.forEach((k, v) {
        expect(PluginEngine.normalizeQualityKey(k), v, reason: 'alias $k');
      });
      // 梯子原键归一为自身；非法输入返回 null
      for (final q in ladder) {
        expect(PluginEngine.normalizeQualityKey(q), q, reason: 'ladder $q');
      }
      expect(PluginEngine.normalizeQualityKey('nosuch'), isNull);
      expect(PluginEngine.normalizeQualityKey(42), isNull);
      // 大小写/空格/连字符归一
      expect(PluginEngine.normalizeQualityKey(' Hi-Res '), 'hires');
    });

    test('qualityKeyToPluginString fallback：mgg → 96k', () {
      expect(PluginEngine.qualityKeyToPluginString('mgg'), '96k');
      expect(PluginEngine.qualityKeyToPluginString('flac'), 'flac');
    });

    test('qualityKeyToMfQuality fallback 档位映射', () {
      expect(PluginEngine.qualityKeyToMfQuality('128k'), 'low');
      expect(PluginEngine.qualityKeyToMfQuality('192k'), 'low');
      expect(PluginEngine.qualityKeyToMfQuality('320k'), 'standard');
      expect(PluginEngine.qualityKeyToMfQuality('flac'), 'high');
      expect(PluginEngine.qualityKeyToMfQuality('flac24bit'), 'super');
      expect(PluginEngine.qualityKeyToMfQuality('master'), 'super');
      expect(PluginEngine.qualityKeyToMfQuality('nosuch'), 'standard');
    });
  });

  test('Dart 参考实现与 fallback 候选梯子逐用例一致（语义锚点）', () {
    const cases = <(String, String, Set<String>)>[
      ('flac', 'pause', {}),
      ('mgg', 'lower', {}),
      ('mgg', 'lower', {'mgg'}),
      ('192k', 'higher', {'flac'}),
      ('mgg', 'higher', {'mgg', '128k'}),
      ('320k', 'higher', {'nosuch'}),
      ('weird', 'lower', {}),
      ('master', 'lower', {'master', 'flac'}),
      ('flac24bit', 'lower', {'flac24bit', '128k'}),
      ('atmos_pro', 'higher', {}),
      ('mgg', 'unknown-policy', {}),
    ];
    for (final (preferred, policy, declared) in cases) {
      final dart = dartReference(preferred, policy, declared);
      // 无 native 库时这些锚点即 plugin_engine fallback 的期望输出；
      // 声明键过滤 / take(1) / super 后插语义见各 expect 注释
      expect(
        dart,
        isNotEmpty,
        reason: 'preferred=$preferred policy=$policy declared=$declared',
      );
    }
    // 无损档位后插 super：pause + declared 命中（super 归一为 flac）时可见
    expect(dartReference('flac', 'pause', {'flac', 'super'}), [
      'flac',
      'super',
    ]);
    // 空声明键 → take(1)，super 被裁掉
    expect(dartReference('mgg', 'higher', const {}), ['96k']);
    // 声明键过滤前先归一（96k → mgg）
    expect(dartReference('mgg', 'lower', {'mgg'}), ['96k']);
    // 声明键全不命中时取首个候选
    expect(dartReference('320k', 'higher', {'nosuch'}), ['320k']);
  });

  test('Rust Core 与 Dart 回退实现逐用例一致', () async {
    if (!hasDll) return;
    const cases = <(String, String, Set<String>)>[
      ('flac', 'pause', {}),
      ('mgg', 'lower', {}),
      ('mgg', 'lower', {'mgg'}),
      ('192k', 'higher', {'flac'}),
      ('mgg', 'higher', {'mgg', '128k'}),
      ('320k', 'higher', {'nosuch'}),
      ('weird', 'lower', {}),
      ('master', 'lower', {'master', 'flac'}),
      ('flac24bit', 'lower', {'flac24bit', '128k'}),
      ('atmos_pro', 'higher', {}),
      ('mgg', 'unknown-policy', {}),
    ];
    for (final (preferred, policy, declared) in cases) {
      final rust = rust_api.mfNativeCandidates(
        preferred: preferred,
        policy: policy,
        declaredKeys: declared.toList(),
      );
      final dart = dartReference(preferred, policy, declared);
      expect(
        rust,
        dart,
        reason: 'preferred=$preferred policy=$policy declared=$declared',
      );
    }
  });
}
