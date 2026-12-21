import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xianyu_watch/src/backup/watch_backup.dart';
import 'package:xianyu_watch/src/cloud/cloud_registry.dart';
import 'package:xianyu_watch/src/cloud/cloud_types.dart';
import 'package:xianyu_watch/src/cloud/direct_link_cache.dart';
import 'package:xianyu_watch/src/core/secure_store.dart';
import 'package:xianyu_watch/src/core/settings.dart';
import 'package:xianyu_watch/src/favorites/favorites_provider.dart';
import 'package:xianyu_watch/src/i18n/i18n.dart';
import 'package:xianyu_watch/src/player/listen_stats.dart';
import 'package:xianyu_watch/src/sync/playlist_store.dart';
import 'package:xianyu_watch/src/ui/player/quality_label.dart';
import 'package:xianyu_watch/src/update/app_update.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('版本比较（更新检查）', () {
    test('空白/纯空格版本号不抛异常', () {
      expect(() => compareVersions('   ', '1.0.0'), returnsNormally);
      expect(compareVersions('   ', '1.0.0'), -1);
      expect(compareVersions('1.0.0', '  '), 1);
      expect(compareVersions('  ', '\t'), 0);
      expect(compareVersions('', '1.0.0'), -1);
    });

    test('常规语义化版本比较', () {
      expect(compareVersions('v1.2.0', '1.1.9'), 1);
      expect(compareVersions('1.2.0', '1.2.0'), 0);
      expect(compareVersions('1.2.0-beta.1', '1.2.0'), -1);
      expect(compareVersions('1.2.1', '1.2.0-beta.3'), 1);
    });
  });

  group('音质显示名', () {
    test('非 flac 档位显示真实档位名（设置页与播放页共用）', () {
      expect(qualityLabel('320k'), '320K');
      expect(qualityLabel('128k'), '128K');
      expect(qualityLabel('192k'), '192K');
      expect(qualityLabel('flac'), 'FLAC');
      expect(qualityLabel('flac24bit'), 'FLAC24');
      expect(qualityLabel('hires'), 'Hi-Res');
      expect(qualityLabel(null), 'HQ');
    });
  });

  group('收藏状态', () {
    test('contains 按路径命中', () {
      final s = FavoritesState(
        entries: [
          const FavoriteEntry(
            path: '/music/a.flac',
            title: 'A',
            artist: '',
            album: '',
            addedAt: 1,
          ),
        ],
      );
      expect(s.contains('/music/a.flac'), isTrue);
      expect(s.contains('/music/b.flac'), isFalse);
    });
  });

  group('功能页入口', () {
    test('默认顺序与标签表一致且归一化去重', () {
      expect(kDefaultHubEntryOrder.toSet(), kHubEntryLabels.keys.toSet());
      expect(normalizeHubEntryOrder(null), kDefaultHubEntryOrder);
      expect(
        normalizeHubEntryOrder(['settings', 'settings', 'x']).first,
        'settings',
      );
      expect(
        normalizeHubEntryOrder(['settings']).length,
        kDefaultHubEntryOrder.length,
      );
    });
  });

  group('听歌时长采样器', () {
    final t0 = DateTime(2026, 1, 1, 12);

    test('1x 连续播放按播放位置增量累计', () {
      final s = ListenTimeSampler();
      expect(
        s.sample(
          playing: false,
          position: 0,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0,
        ),
        0,
      );
      expect(
        s.sample(
          playing: true,
          position: 0.2,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0.add(const Duration(milliseconds: 200)),
        ),
        closeTo(0.2, 1e-9),
      );
      expect(
        s.sample(
          playing: true,
          position: 1.2,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0.add(const Duration(milliseconds: 1200)),
        ),
        closeTo(1.0, 1e-9),
      );
    });

    test('2x 倍速按有效倍速换算回墙钟时间', () {
      final s = ListenTimeSampler()
        ..sample(
          playing: true,
          position: 0,
          epoch: 0,
          path: 'a',
          effectiveRate: 2,
          at: t0,
        );
      final counted = s.sample(
        playing: true,
        position: 2.0,
        epoch: 0,
        path: 'a',
        effectiveRate: 2,
        at: t0.add(const Duration(seconds: 1)),
      );
      expect(counted, closeTo(1.0, 1e-9));
    });

    test('seek / 切歌导致代次或曲目变化时不计时', () {
      final s = ListenTimeSampler()
        ..sample(
          playing: true,
          position: 10,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0,
        );
      // 同曲 seek +60s：位置代次自增 → 不计入跳变
      expect(
        s.sample(
          playing: true,
          position: 70,
          epoch: 1,
          path: 'a',
          effectiveRate: 1,
          at: t0.add(const Duration(milliseconds: 200)),
        ),
        0,
      );
      expect(
        s.sample(
          playing: true,
          position: 70.2,
          epoch: 1,
          path: 'a',
          effectiveRate: 1,
          at: t0.add(const Duration(milliseconds: 400)),
        ),
        closeTo(0.2, 1e-9),
      );
      // 切歌（path 变化）不计
      expect(
        s.sample(
          playing: true,
          position: 5,
          epoch: 1,
          path: 'b',
          effectiveRate: 1,
          at: t0.add(const Duration(milliseconds: 600)),
        ),
        0,
      );
    });

    test('暂停、缓冲、系统挂起（后台播放）处理', () {
      final s = ListenTimeSampler()
        ..sample(
          playing: true,
          position: 5,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0,
        );
      // 暂停 60s（位置未推进）
      expect(
        s.sample(
          playing: false,
          position: 5,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0.add(const Duration(seconds: 60)),
        ),
        0,
      );
      // 恢复播放 0.2s
      expect(
        s.sample(
          playing: true,
          position: 5.2,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0.add(const Duration(seconds: 60, milliseconds: 200)),
        ),
        closeTo(0.2, 1e-9),
      );
      // 缓冲 1s：playing=true 但位置不动
      expect(
        s.sample(
          playing: true,
          position: 5.2,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0.add(const Duration(seconds: 61)),
        ),
        0,
      );
      // 系统挂起 120s，期间后台持续播放 120s 位置同步推进 → 应计入
      expect(
        s.sample(
          playing: true,
          position: 125.2,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0.add(const Duration(seconds: 181)),
        ),
        closeTo(120.0, 0.01),
      );
    });

    test('同代次异常跳位拒收并重建基线', () {
      final s = ListenTimeSampler()
        ..sample(
          playing: true,
          position: 0,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0,
        );
      expect(
        s.sample(
          playing: true,
          position: 50,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0.add(const Duration(milliseconds: 200)),
        ),
        0,
      );
      expect(
        s.sample(
          playing: true,
          position: 50.2,
          epoch: 0,
          path: 'a',
          effectiveRate: 1,
          at: t0.add(const Duration(milliseconds: 400)),
        ),
        closeTo(0.2, 1e-9),
      );
    });
  });

  group('英文模式动态错误本地化', () {
    setUp(() => I18n.setMode(I18nMode.en));
    tearDown(() => I18n.setMode(I18nMode.zhCn));

    test('异常包装/原因词条/前缀模板', () {
      expect(
        localizeError(StateError('无法获取播放链接')),
        'Cannot get the playback URL',
      );
      expect(
        localizeMessage('播放失败：Bad state: 无法获取播放链接'),
        'Playback failed: Cannot get the playback URL',
      );
      expect(
        localizeMessage('播放失败：直链无效'),
        'Playback failed: Invalid direct link',
      );
      expect(
        localizeMessage('播放失败：音源请求超时'),
        'Playback failed: Source request timed out',
      );
      expect(
        localizeError(Exception('扫描失败：网盘数据解析失败')),
        'Scan failed: Failed to parse cloud drive data',
      );
    });

    test('带参数错误/分号列表/插件更新文案', () {
      expect(
        localizeMessage('验证码将发送至 13800000000'),
        'Verification code will be sent to 13800000000',
      );
      expect(
        localizeMessage('操作过于频繁，请 30 秒后再试'),
        'Too many attempts. Try again in 30 s',
      );
      expect(localizeMessage('服务异常(503)'), 'Service error (503)');
      expect(
        localizeMessage('更新失败: 脚本更新内容无效'),
        'Update failed: Invalid plugin update content',
      );
      expect(
        localizeMessage('播放失败：直链无效；安装失败'),
        'Playback failed: Invalid direct link; Install failed',
      );
      expect(localizeMessage('某插件 已更新到 1.2.0'), '某插件 updated to 1.2.0');
    });

    test('未知文案原样返回，中文模式不做英文替换', () {
      expect(localizeMessage('未知的动态报错'), '未知的动态报错');
      expect(localizeMessage('Playback failed'), 'Playback failed');
      I18n.setMode(I18nMode.zhCn);
      expect(localizeMessage('直链无效'), '直链无效');
      expect(localizeError(StateError('无法获取播放链接')), '无法获取播放链接');
    });
  });

  group('云歌单损坏识别', () {
    test('默认 loadAll 兜底为空，failOnCorrupt=true 时抛错', () async {
      SharedPreferences.setMockInitialValues({
        'xianyu_watch_cloud_playlists_v1': '{broken',
      });
      expect(await CloudPlaylistStore.loadAll(), isEmpty);
      await expectLater(
        CloudPlaylistStore.loadAll(failOnCorrupt: true),
        throwsA(anything),
      );
    });
  });

  group('备份/恢复', () {
    test('hubEntryOrder 与 scanFormats 随备份导出并能恢复', () async {
      SharedPreferences.setMockInitialValues({});
      final c1 = ProviderContainer();
      addTearDown(c1.dispose);
      final base = await c1.read(settingsProvider.future);
      const order = [
        'settings',
        'search',
        'local',
        'favorites',
        'playlists',
        'toplist',
        'daily',
        'account',
      ];
      await c1
          .read(settingsProvider.notifier)
          .saveAll(base.copyWith(hubEntryOrder: order, scanFormats: ['mp3']));
      final json = await c1.read(watchBackupProvider).exportJson();
      final decoded = jsonDecode(json) as Map<String, dynamic>;
      final slot =
          ((decoded['data'] as Map)['settings'] as Map)['watch'] as Map;
      expect(slot['hubEntryOrder'], order);
      expect(slot['scanFormats'], ['mp3']);

      SharedPreferences.setMockInitialValues({});
      final c2 = ProviderContainer();
      addTearDown(c2.dispose);
      final before = await c2.read(settingsProvider.future);
      expect(before.hubEntryOrder, kDefaultHubEntryOrder);
      final result = await c2.read(watchBackupProvider).importJson(json);
      expect(result['settings'], 1);
      final after = c2.read(settingsProvider).valueOrNull!;
      expect(after.hubEntryOrder, order);
      expect(after.scanFormats, ['mp3']);
    });
  });

  group('登出网盘清理辅助', () {
    test('SecureStore.delete 同时清理安全存储与 SharedPreferences 回退副本', () async {
      SharedPreferences.setMockInitialValues({'xy.test.key': 'sealed'});
      await SecureStore.delete('xy.test.key');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('xy.test.key'), isNull);
    });

    test('DirectLinkCache.clear 清空直链缓存', () async {
      DirectLinkCache.instance.put(
        'cloud://p/a/f',
        const CloudDirectLink(url: 'https://example.invalid/x'),
      );
      DirectLinkCache.instance.clear();
      final cached = await DirectLinkCache.instance.get(
        'cloud://p/a/f',
        const Duration(minutes: 5),
      );
      expect(cached, isNull);
    });
  });

  group('英文词典覆盖', () {
    test('腕上端 UI 的 tr 中文字面量均有英文词条', () {
      final keys = enDict.keys.toSet();
      // tr('a' 'b', ...) 允许相邻字面量拼接，这里把连续字面量合并后再比对
      final callRe = RegExp(r"\btr\(\s*((?:'(?:\\.|[^'\\])*'\s*)+)");
      final litRe = RegExp(r"'((?:\\.|[^'\\])*)'");
      final missing = <String>{};
      final files = <File>[
        File('lib/app.dart'),
        ...Directory('lib/src/ui')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart')),
      ];
      for (final f in files) {
        final text = f.readAsStringSync();
        for (final m in callRe.allMatches(text)) {
          final buf = StringBuffer();
          for (final lit in litRe.allMatches(m.group(1)!)) {
            buf.write(
              lit.group(1)!.replaceAll(r"\'", "'").replaceAll(r'\n', '\n'),
            );
          }
          final raw = buf.toString();
          if (RegExp(r'[\u4e00-\u9fff]').hasMatch(raw) && !keys.contains(raw)) {
            missing.add(raw);
          }
        }
      }
      expect(missing, isEmpty, reason: '缺少英文词条: $missing');
    });

    test('网盘服务商显示名均有英文词条', () {
      final keys = enDict.keys.toSet();
      final missing = [
        for (final p in cloudProviders)
          if (RegExp(r'[\u4e00-\u9fff]').hasMatch(p.displayName) &&
              !keys.contains(p.displayName))
            p.displayName,
      ];
      expect(missing, isEmpty, reason: '缺少网盘服务商英文词条: $missing');
    });
  });
}
