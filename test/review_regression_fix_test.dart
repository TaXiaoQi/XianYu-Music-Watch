import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_watch/src/auth/auth_provider.dart';
import 'package:xianyu_watch/src/cloud/cloud_registry.dart';
import 'package:xianyu_watch/src/core/app_http.dart';
import 'package:xianyu_watch/src/core/json_parse.dart';
import 'package:xianyu_watch/src/core/keep_alive.dart';
import 'package:xianyu_watch/src/i18n/i18n.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HTTP 私网地址校验', () {
    test('拦截 IPv4/IPv6 回环、私网、链路本地与映射地址', () {
      const blocked = [
        '127.0.0.1',
        '10.0.0.1',
        '172.16.0.1',
        '192.168.1.1',
        '169.254.1.1',
        '100.64.0.1',
        '0.0.0.0',
        '224.0.0.1',
        '::1',
        '::',
        'fd00::1',
        'fd12:3456::1',
        'fe80::1',
        '::ffff:127.0.0.1',
        'localhost',
        'foo.localhost',
        'foo.localhost.',
        '[fd00::1]',
      ];
      for (final host in blocked) {
        expect(isPrivateHost(host), isTrue, reason: 'should block $host');
      }
    });

    test('放行公网 IP 与普通域名', () {
      for (final host in [
        '8.8.8.8',
        '1.1.1.1',
        '2001:4860:4860::8888',
        '::ffff:8.8.8.8',
        'example.com',
      ]) {
        expect(isPrivateHost(host), isFalse, reason: 'should allow $host');
      }
    });

    test('validateHop 拒绝 IPv6 ULA URL', () async {
      await expectLater(
        validateHop(Uri.parse('http://[fd00::1]/secret'), false),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        validateHop(Uri.parse('http://[::1]/'), false),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        validateHop(Uri.parse('https://8.8.8.8/'), false),
        completes,
      );
      await expectLater(
        validateHop(Uri.parse('ftp://example.com/'), false),
        throwsA(isA<HttpException>()),
      );
    });
  });

  group('联动保活通道', () {
    const channel = MethodChannel('xianyu/keep_alive');
    late List<String> calls;
    var startResult = true;

    setUp(() async {
      calls = <String>[];
      startResult = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'start') return startResult;
            return null;
          });
      await LinkKeepAlive.stop();
      calls.clear();
    });

    tearDown(() async {
      await LinkKeepAlive.stop();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('启动幂等，切回独立可停止并再次启动', () async {
      await LinkKeepAlive.start();
      await LinkKeepAlive.start();
      expect(calls, ['start']);

      await LinkKeepAlive.stop();
      await LinkKeepAlive.stop();
      expect(calls, ['start', 'stop']);

      await LinkKeepAlive.start();
      expect(calls, ['start', 'stop', 'start']);
    });

    test('原生返回 false 时视为未启动，允许重试', () async {
      startResult = false;
      await LinkKeepAlive.start();
      await LinkKeepAlive.start();
      expect(calls, ['start', 'start']);

      startResult = true;
      await LinkKeepAlive.start();
      expect(calls, ['start', 'start', 'start']);
      await LinkKeepAlive.stop();
      expect(calls.last, 'stop');
    });
  });

  group('语言解析与 JSON 工具', () {
    test('设置语言值映射为对应 I18nMode', () {
      expect(i18nModeForLanguage('zhCN'), I18nMode.zhCn);
      expect(i18nModeForLanguage('zhTW'), I18nMode.zhTw);
      expect(i18nModeForLanguage('en'), I18nMode.en);
    });

    test('JSON 助手做形态校验并提供安全读取', () {
      expect(decodeJsonMap('{"a":1}'), {'a': 1});
      expect(decodeJsonList('[1,2]'), [1, 2]);
      expect(() => decodeJsonMap('[]'), throwsFormatException);
      expect(() => decodeJsonList('{}'), throwsFormatException);
      expect(asJsonMap({'k': 'v'}), {'k': 'v'});
      expect(() => asJsonMap('x'), throwsFormatException);
      expect(() => asJsonList(1), throwsFormatException);
      expect(jsonString(null, fallback: 'x'), 'x');
      expect(jsonInt('42'), 42);
      expect(jsonInt('bad', fallback: 7), 7);
      expect(jsonDouble('1.5'), 1.5);
      expect(jsonBool('true'), isTrue);
      expect(jsonBool('false'), isFalse);
    });
  });

  group('认证与网盘注册表', () {
    test('AuthException 透传人机验证标记', () {
      final e = AuthException('需要验证', code: 428, captchaRequired: true);
      expect(e.code, 428);
      expect(e.captchaRequired, isTrue);
      expect(e.toString(), '需要验证');
    });

    test('requireCloudProvider 对非法 id 明确抛 ArgumentError', () {
      expect(requireCloudProvider('baidu').id, 'baidu');
      expect(
        () => requireCloudProvider('not-a-provider'),
        throwsA(isA<ArgumentError>()),
      );
    });
  });
}
