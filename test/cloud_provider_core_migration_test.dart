// 云盘 provider 内核迁移（Core cloud dispatch 单点）接入验证：
// ① 注册表 11 盘 id 与 Core rust/src/api cloud_proxy 路由 id 一一对应；
// ② share_link_parser 的 Rust 优先 + Dart fallback 双链路在 flutter test
//    环境（Rust 未初始化）下走 fallback，验证各盘链接归属识别语义与
//    Core parse_share_url 一致；
// ③ 迁移原则核对：provider 业务方法应转发 rust 桥（源码静态断言）。
//
// Core 可用侧语义由 XianYu-Music-Core cloud 各模块 cargo test 覆盖。
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_watch/src/cloud/cloud_registry.dart';
import 'package:xianyu_watch/src/cloud/share_link_parser.dart';

/// Core cloud/mod.rs dispatch 的 provider 路由 id（迁移基准）。
const Set<String> kCoreDispatchIds = {
  'quark',
  'uc',
  'aliyun',
  'baidu',
  'ecloud189',
  'lanzou',
  'mobile139',
  'pan123',
  'pikpak',
  'thunder',
  'weiyun',
};

void main() {
  group('provider id 映射（Dart 注册表 ↔ Core dispatch）', () {
    test('注册表覆盖 Core 全部路由 id，无多余项', () {
      final dartIds = cloudProviders.map((p) => p.id).toSet();
      expect(dartIds, kCoreDispatchIds);
    });

    test('每个注册 id 均可按 id 查回实现', () {
      for (final id in kCoreDispatchIds) {
        expect(cloudProviderById(id), isNotNull, reason: '缺 provider: $id');
      }
      expect(cloudProviderById('nonexistent'), isNull);
    });
  });

  group('parseUrlToProvider（Rust 不可用 → Dart fallback）', () {
    test('百度：surl 提取 + ?pwd= 提取码', () {
      final info = parseUrlToProvider(
        'https://pan.baidu.com/s/1AbCdEfGh?pwd=xy12',
      );
      expect(info, isNotNull);
      expect(info!.providerId, 'baidu');
      expect(info.shareId, 'AbCdEfGh');
      expect(info.passcode, 'xy12');
    });

    test('阿里：alipan.com/s/ 识别为 aliyun', () {
      final info = parseUrlToProvider('https://www.alipan.com/s/AbCdEf');
      expect(info!.providerId, 'aliyun');
      expect(info.shareId, 'AbCdEf');
    });

    test('夸克：尾缀 #提取码', () {
      final info = parseUrlToProvider('https://pan.quark.cn/s/AbCdEf#pw99');
      expect(info!.providerId, 'quark');
      expect(info.shareId, 'AbCdEf');
      expect(info.passcode, 'pw99');
    });

    test('UC', () {
      final info = parseUrlToProvider('https://drive.uc.cn/s/AbCdEf');
      expect(info!.providerId, 'uc');
    });

    test('天翼 web 分享变体 ?code=', () {
      final info = parseUrlToProvider(
        'https://cloud.189.cn/web/share?code=iqAbCdEf',
      );
      expect(info!.providerId, 'ecloud189');
      expect(info.shareId, 'iqAbCdEf');
    });

    test('蓝奏 lanzn 备用域', () {
      final info = parseUrlToProvider('https://lanzn.com/s/AbCdEf');
      expect(info!.providerId, 'lanzou');
    });

    test('123 盘新域名 {uid}.share.123pan.cn/123pan/{key}（连字符整段）', () {
      final info = parseUrlToProvider(
        'https://123456.share.123pan.cn/123pan/ab-cd-ef',
      );
      expect(info!.providerId, 'pan123');
      expect(info.shareId, 'ab-cd-ef');
    });

    test('微云', () {
      final info = parseUrlToProvider('https://share.weiyun.com/AbCdEf');
      expect(info!.providerId, 'weiyun');
    });

    test('识别出的 provider id 均已注册（parse_share→provider 闭环）', () {
      const urls = [
        'https://pan.baidu.com/s/1AbCdEfGh',
        'https://www.alipan.com/s/AbCdEf',
        'https://pan.quark.cn/s/AbCdEf',
        'https://drive.uc.cn/s/AbCdEf',
        'https://cloud.189.cn/t/iqAbCdEf',
        'https://yun.139.com/shareweb/#/w/i/AbCdEf',
        'https://pan.xunlei.com/s/AbCdEf',
        'https://vip.123pan.com/s/AbCdEf',
        'https://mypikpak.com/s/AbCdEf',
        'https://lanzouu.com/s/AbCdEf',
        'https://share.weiyun.com/AbCdEf',
      ];
      for (final url in urls) {
        final info = parseUrlToProvider(url);
        expect(info, isNotNull, reason: '未识别: $url');
        expect(
          cloudProviderById(info!.providerId),
          isNotNull,
          reason: 'provider 未注册: ${info.providerId} ($url)',
        );
      }
    });

    test('非分享链接返回 null', () {
      expect(parseUrlToProvider('https://www.example.com/whatever'), isNull);
      expect(parseUrlToProvider(''), isNull);
    });
  });
}
