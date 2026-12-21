import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xianyu_watch/src/home/daily_recommend.dart';
import 'package:xianyu_watch/src/i18n/i18n.dart';
import 'package:xianyu_watch/src/i18n/s2t_table.dart';
import 'package:xianyu_watch/src/lyrics/lyrics_repository.dart';
import 'package:xianyu_watch/src/player/media_url.dart';
import 'package:xianyu_watch/src/rust/frb_generated.dart' show RustLib;

// ====== 第六波 Core 接入：Rust Core 与 Dart fallback 双路径 ======
// 照抄 plugin_quality_native_candidates_core_test.dart 的模式：
// XIANYU_DLL（或 rust/target/debug/xianyu_core.dll）可用时初始化 RustLib，
// 断言 Core 单点实现与 Dart fallback 参考实现逐用例一致；flutter test 环境
// 无 native 库时仅验证本地 fallback 语义（Dart 侧 try/catch 降级路径）。
// Core 侧语义另由 rust/src/api/mod.rs 单测覆盖（cargo test）。

final dllPath =
    Platform.environment['XIANYU_DLL'] ??
    p.join('rust', 'target', 'debug', 'xianyu_core.dll');
final hasDll = File(dllPath).existsSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (!hasDll) return;
    await RustLib.init(externalLibrary: ExternalLibrary.open(dllPath));
  });

  group(
    '歌词行边界规整（parsePayload → Core normalize_line_boundaries / 本地 fallback）',
    () {
      const payload = '''
{"lines":[
  {"timeMs":1000,"endTimeMs":1000,"text":"a","words":[]},
  {"timeMs":5000,"endTimeMs":8000,"text":"b","words":[
    {"text":"cd","start":5.0,"end":6.0,"romaji":"r"}]},
  {"timeMs":0,"endTimeMs":0,"text":"x","translation":"t","speaker":"s",
   "secondary":["b1"],"isBg":true,"isDuet":true,"isDuetPartner":true}
]}
''';

      test('无效终点末行 +5s；多字词拆分且 romaji 保留首字（Core 契约）', () {
        final lines = parsePayload(payload);
        expect(lines.length, 3);
        // 首行无效终点 → 下一行起点前 300ms（gap=4000 → lead-in=300）
        expect(lines[0].endTimeMs, 4700);
        // 中间行终点合法，原样保留
        expect(lines[1].endTimeMs, 8000);
        // 末行无效终点 → +5s
        expect(lines[2].endTimeMs, 5000);
        // 多字词拆单字，romaji 只留首字
        expect(lines[1].words.map((w) => w.text).toList(), ['c', 'd']);
        expect(lines[1].words[0].romaji, 'r');
        expect(lines[1].words[1].romaji, isNull);
        // 行级附加字段透传
        expect(lines[2].translation, 't');
        expect(lines[2].speaker, 's');
        expect(lines[2].secondary, ['b1']);
        expect(lines[2].isBg, isTrue);
        expect(lines[2].isDuet, isTrue);
        expect(lines[2].isDuetPartner, isTrue);
      });

      test('词尾被下一词起点钳制（Core 契约）', () {
        final lines = parsePayload(
          '{"lines":[{"timeMs":1000,"endTimeMs":5000,'
          '"text":"a","words":[{"text":"a","start":1.0,"end":3.0},'
          '{"text":"b","start":2.0,"end":2.005}]}]}',
        );
        expect(lines.single.words[0].end, 2.0);
        expect(lines.single.words[1].end, 2.02);
      });
    },
  );

  group('媒体 URL / 请求头规整（Core media_platform / 本地 fallback）', () {
    test('sanitizeMediaUrl：截取与脏字符剥离', () {
      expect(
        sanitizeMediaUrl('x https://a.com/1 http://b.com/2'),
        'https://a.com/1 http://b.com/2',
      );
      expect(sanitizeMediaUrl('https://a.com/x.flac`'), 'https://a.com/x.flac');
      expect(sanitizeMediaUrl('not a url'), '');
    });

    test('normalizeMediaRequestHeaders：酷狗补 Referer/Origin', () {
      final headers = normalizeMediaRequestHeaders(
        'https://service.kugou.com/1.flac',
        const {'X-Tag': 'v'},
      );
      expect(headers?['X-Tag'], 'v');
      expect(headers?['Accept'], 'audio/*,*/*;q=0.8');
      expect(headers?['Referer'], 'https://www.kugou.com/');
      expect(headers?['Origin'], 'https://www.kugou.com');
    });

    test('normalizeMediaRequestHeaders：无效 URL 原样返回', () {
      final raw = {'A': 'b'};
      expect(normalizeMediaRequestHeaders('not a url', raw), raw);
      // 网易平台头
      final h = normalizeMediaRequestHeaders(
        'https://music.126.net/1.flac',
        null,
      );
      expect(h?['Referer'], 'https://music.163.com/');
      expect(h?['Origin'], 'https://music.163.com');
    });
  });

  group('每日推荐键与批次工具（Core match_norm/recommend / 本地 fallback）', () {
    DailyRecommendItem item(String name, String singer) => DailyRecommendItem(
      song: {'name': name, 'singer': singer, 'interval': '03:05'},
      reason: 'r',
      strategyId: 'a',
      pluginId: 'p',
    );

    test('dedupKey：强归一 + 主唱拆分（Core recommend_dedup_key 契约）', () {
      expect(item('晴天 (Live)', 'A、B').dedupKey, '晴天|a');
      expect(item('', 'A').dedupKey, isNull);
      expect(item('x', '').dedupKey, isNull);
    });

    test('durationMs：mm:ss → 毫秒', () {
      expect(item('x', 'a').durationMs, 185000);
    });
  });

  group('简繁转换（Core s2t::s2t_convert / 本地 fallback）', () {
    // 用真实字表按两阶段算法推导期望值（与本地实现同一算法）。
    String expected(String input) {
      String stage(
        String s,
        Map<String, String> words,
        Map<String, String> chars,
      ) {
        final buf = StringBuffer();
        for (final ch in s.runes) {
          final c = String.fromCharCode(ch);
          buf.write(words[c] ?? chars[c] ?? c);
        }
        return buf.toString();
      }

      return stage(
        stage(input, s2tPhrases, s2tChars),
        twPhrases,
        twVariantChars,
      );
    }

    test('localizeLyricText 逐字映射一致', () {
      I18n.mode = I18nMode.zhTw;
      const samples = ['简体歌词', '关键字', '与时间无关', '网络'];
      for (final s in samples) {
        expect(localizeLyricText(s), expected(s), reason: s);
      }
      expect(localizeLyricText('abc123'), 'abc123'); // 无汉字原样
      I18n.mode = I18nMode.zhCn;
      expect(localizeLyricText('简体歌词'), '简体歌词');
    });
  });

  if (hasDll) {
    group('Rust Core 可用：Core 与 Dart fallback 输出一致', () {
      test('normalize_line_boundaries 与本地语义一致', () {
        // Rust 初始化后上面 group 的断言即走 Core 路径；此处再验单行末行 +5s 契约
        final lines = parsePayload(
          '{"lines":[{"timeMs":1000,"endTimeMs":1000,"text":"a","words":[]}]}',
        );
        expect(lines.single.endTimeMs, 6000);
      });
    });
  }
}
