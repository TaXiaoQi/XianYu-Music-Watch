// Core 防漂移同步测试：Watch TTL 常量 vs Core 生成的 failure_ledger_policy.json。
// fixture 来源：XianYu-Music-Core/tests/fixtures/failure_ledger_policy.json
// （cargo test --test core_fixtures 生成）。再生成命令见 fixture 内
// regenerate 字段；Core 侧变更后需重新生成并复制到本目录
// （test/fixtures/core/）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_watch/src/plugin/plugin_engine.dart';

// flutter test 默认以包根为 cwd；用 Directory.current 兜底。
Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/core/$name');
  if (!file.existsSync()) {
    file = File('fixtures/core/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final failurePolicy = loadFixture('failure_ledger_policy.json');

void main() {
  group('Watch 熔断 TTL 与 Core fixture 一致（failure_ledger_policy.json）', () {
    Map<String, dynamic> ruleOf(String cls) =>
        ((failurePolicy['ttl'] as Map<String, dynamic>)[cls]
                as Map<String, dynamic>)
            .cast<String, dynamic>();

    test('固定档 TTL 一致', () {
      expect(
        PluginEngine.deterministicBanTtl.inSeconds,
        ruleOf('deterministic')['base'],
      );
      expect(
        PluginEngine.capabilityBanTtl.inSeconds,
        ruleOf('capability')['base'],
      );
    });

    test('Auth 熔断参数一致（base/threshold/cap）', () {
      final auth = ruleOf('auth');
      expect(PluginEngine.authBanTtlBase.inSeconds, auth['base']);
      expect(PluginEngine.authBanThreshold, auth['threshold']);
      // 行为变化点：上限统一为 600s（原 5min，Mobile 持久档 10min 映射）。
      expect(PluginEngine.authBanTtlMax.inSeconds, auth['cap']);
    });

    test('Auth 递增向量逐条一致（Core ban_ttl 语义）', () {
      for (final v in failurePolicy['ttl_vectors'] as List) {
        if ((v as Map)['class'] != 'auth') continue;
        final streak = v['consecutive_failures'] as int;
        expect(
          PluginEngine.banTtlForTest(streak).inSeconds,
          v['expected'],
          reason: 'streak=$streak',
        );
      }
    });
  });
}
