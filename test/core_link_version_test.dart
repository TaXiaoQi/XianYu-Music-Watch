// Core 新模块（cloud/parser + version）Dart 接入测试：
// flutter test 环境下 Rust 未初始化，同步调用抛错 → 验证本地 fallback 语义。
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_watch/src/cloud/share_link_parser.dart';
import 'package:xianyu_watch/src/plugin/plugin_updates.dart';

void main() {
  group('parseUrlToProvider（本地 fallback / Rust 优先）', () {
    test('百度标准链接', () {
      final info = parseUrlToProvider(
        'https://pan.baidu.com/s/1AbCdEfG?pwd=xy12',
      );
      expect(info, isNotNull);
      expect(info!.providerId, 'baidu');
      expect(info.shareId, 'AbCdEfG');
      expect(info.passcode, 'xy12');
    });

    test('夸克尾缀提取码', () {
      final info = parseUrlToProvider('https://pan.quark.cn/s/abc123#提取码:9x8y');
      expect(info, isNotNull);
      expect(info!.providerId, 'quark');
      expect(info.shareId, 'abc123');
      expect(info.passcode, isNotNull);
    });

    test('酷狗 gcid 整串透传语义不受影响（链接导入链路不拆分）', () {
      // gcid 关键词不属于网盘分享链接：解析应返回 null（非 11 盘域）。
      expect(parseUrlToProvider('gcid_SfS8f9asdfewr123'), isNull);
    });

    test('未识别返回 null', () {
      expect(parseUrlToProvider('https://example.com/whatever'), isNull);
    });
  });

  group('compareVersions（对齐 Core：prerelease < stable、数值>字符串）', () {
    test('数值段', () {
      expect(compareVersions('1.2.3', '1.2.2'), greaterThan(0));
      expect(compareVersions('1.2.3', '1.2.3'), 0);
      expect(compareVersions('1.2.10', '1.2.9'), greaterThan(0));
      expect(compareVersions('2.0', '2'), 0);
    });

    test('prerelease < stable（旧本地实现返回 0，现对齐 Core）', () {
      expect(compareVersions('1.0.0-beta', '1.0.0'), lessThan(0));
      expect(compareVersions('1.0.0', '1.0.0-beta'), greaterThan(0));
    });

    test('数值恒大于字符串（缺段补 0 的另一半）', () {
      // '1.0.0-alpha' 第 4 段 Str < 缺段 Num(0)
      expect(compareVersions('1.0.0-alpha', '1.0.0'), lessThan(0));
      expect(compareVersions('1.0.a', '1.0.1'), lessThan(0));
    });

    test('任意段数 / [._+] 分隔 / v 前缀 / 数字字母边界', () {
      expect(compareVersions('v1.2.3', '1.2.3'), 0);
      expect(compareVersions('1_2_3', '1.2.3'), 0);
      expect(compareVersions('1.0.0alpha', '1.0.0'), lessThan(0));
      expect(compareVersions('1a', '1'), lessThan(0));
    });
  });
}
