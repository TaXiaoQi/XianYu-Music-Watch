import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 设置持久化「读 ↔ 写」源码级一致性守卫（与移动端同款）。
/// 三份清单必须同键空间：加载侧 getter 链（settings.dart）、persist() 落盘
/// 清单（prefs.setX）、统一后端 kv 镜像（settings_backend.dart）。
const _readOnlyAllowlist = <String>{};

const _loadFiles = ['lib/src/core/settings.dart'];
const _saveFiles = ['lib/src/core/settings.dart'];
const _kvMirrorFile = 'lib/src/core/settings_backend.dart';

void main() {
  test('settings load/save/kv-mirror key parity', () {
    final loaded = <String>{};
    final saved = <String>{};
    final kvMirrored = <String>{};

    for (final path in _loadFiles) {
      final f = File(path);
      expect(f.existsSync(), isTrue, reason: '找不到待审计文件 $path');
      final src = f.readAsStringSync();
      loaded.addAll(
        RegExp(
          r"\.get(?:String|Bool|Int|Double|StringList)\(\s*'(\w+)'",
        ).allMatches(src).map((m) => m.group(1)!),
      );
    }
    for (final path in _saveFiles) {
      final src = File(path).readAsStringSync();
      saved.addAll(
        RegExp(
          r"prefs\.set(?:String|Bool|Int|Double|StringList)\(\s*'(\w+)'",
        ).allMatches(src).map((m) => m.group(1)!),
      );
    }
    final kvSrc = File(_kvMirrorFile).readAsStringSync();
    kvMirrored.addAll(
      RegExp(
        r"'(\w+)':\s*jsonEncode\(",
      ).allMatches(kvSrc).map((m) => m.group(1)!),
    );

    final missingSaves = loaded
        .difference(saved)
        .difference(_readOnlyAllowlist);
    final deadSaves = saved.difference(loaded).difference(_readOnlyAllowlist);
    final kvMissing = saved.difference(kvMirrored);
    final kvExtra = kvMirrored.difference(saved);

    expect(
      missingSaves,
      isEmpty,
      reason:
          '以下设置键在加载侧存在但 persist() 未落盘（重启即回默认）：'
          '${missingSaves.toList()..sort()}',
    );
    expect(
      deadSaves,
      isEmpty,
      reason:
          '以下键在 persist() 落盘但加载侧从不读取（僵尸键）：'
          '${deadSaves.toList()..sort()}',
    );
    expect(
      kvMissing,
      isEmpty,
      reason:
          'persist() 有此键但统一后端 kv 镜像缺失：'
          '${kvMissing.toList()..sort()}',
    );
    expect(
      kvExtra,
      isEmpty,
      reason:
          '统一后端 kv 镜像存在 persist() 没有的键：'
          '${kvExtra.toList()..sort()}',
    );
  });
}
