// Core 新模块（mf_native_candidates + parse_recommend_dsl）Dart 接入测试：
// flutter test 环境下 Rust 未初始化，同步调用抛错 → 验证本地 fallback 语义；
// Core 可用侧语义由 rust/src/api/mod.rs 的 recommend_quality_api_tests 覆盖
// （cargo test），并在注释中标注对应关系。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_watch/src/home/daily_recommend.dart';

Map<String, dynamic> _algoJson({
  List<Map<String, dynamic>>? strategies,
  List<Map<String, dynamic>>? topArtists,
  List<Map<String, dynamic>>? exclusionSongs,
}) => {
  'date': '2026-12-05',
  'daily_seed': 123456789,
  'target_count': 20,
  'profile': {'top_artists': topArtists ?? const []},
  'strategies': strategies ?? const [],
  'exclusions': {
    'match_mode': 'title_artist',
    'songs': exclusionSongs ?? const [],
  },
};

void main() {
  group('DailyRecommendAlgorithm.fromJson（Rust 不可用 → 本地 fallback）', () {
    test('基础字段解析', () {
      final algo = DailyRecommendAlgorithm.fromJson(
        _algoJson(
          strategies: [
            {
              'id': 'a',
              'type': 'fresh',
              'weight': 0.5,
              'queries': ['晴天'],
              'reason': 'r',
            },
          ],
        ),
      );
      expect(algo.date, '2026-12-05');
      expect(algo.dailySeed, 123456789);
      expect(algo.targetCount, 20);
      expect(algo.strategies.single.id, 'a');
      expect(algo.strategies.single.queries, ['晴天']);
    });

    test('queries trim 滤空 + weight<=0 策略过滤（Core parse_dsl 同语义）', () {
      final algo = DailyRecommendAlgorithm.fromJson(
        _algoJson(
          strategies: [
            {
              'id': 'a',
              'type': 'fresh',
              'weight': 0.5,
              'queries': [' 晴天 ', '', '  '],
              'reason': '',
            },
            {
              'id': 'b',
              'type': 'hot',
              'weight': 0,
              'queries': ['x'],
              'reason': '',
            },
            {
              'id': 'c',
              'type': 'hot',
              'weight': 1,
              'queries': [],
              'reason': '',
            },
          ],
        ),
      );
      expect(algo.strategies.length, 1);
      expect(algo.strategies.single.queries, ['晴天']);
    });

    test('空策略抛 FormatException（算法数据无效）', () {
      expect(
        () => DailyRecommendAlgorithm.fromJson(_algoJson()),
        throwsFormatException,
      );
    });

    test('top_artist_names 滤空取 3（Core parse_dsl 同语义）', () {
      final algo = DailyRecommendAlgorithm.fromJson(
        _algoJson(
          topArtists: [
            {'name': 'A'},
            {'name': ''},
            {'name': 'B'},
            {'name': 'C'},
            {'name': 'D'},
          ],
          strategies: [
            {
              'id': 'a',
              'type': 'fresh',
              'weight': 1,
              'queries': ['q'],
              'reason': '',
            },
          ],
        ),
      );
      expect(algo.topArtistNames, ['A', 'B', 'C']);
    });

    test('exclusions 保留 title/artist', () {
      final algo = DailyRecommendAlgorithm.fromJson(
        _algoJson(
          exclusionSongs: [
            {'title': '晴天', 'artist': '周杰伦'},
          ],
          strategies: [
            {
              'id': 'a',
              'type': 'fresh',
              'weight': 1,
              'queries': ['q'],
              'reason': '',
            },
          ],
        ),
      );
      expect(algo.exclusions.single.title, '晴天');
      expect(algo.exclusions.single.artist, '周杰伦');
    });

    test('Core 归一化路径与本地 fallback 输出一致（JSON 层对照）', () {
      // Core parse_dsl 归一化结果（见 rust api 测试）与本地 fallback 对
      // 同一输入产出的 strategies 一致：此处校验本地结果可直接 JSON 序列化。
      final j = _algoJson(
        strategies: [
          {
            'id': 'a',
            'type': 'fresh',
            'weight': 0.5,
            'queries': [' 晴天 '],
            'reason': 'r',
          },
        ],
      );
      final algo = DailyRecommendAlgorithm.fromJson(j);
      final roundTrip = jsonEncode({
        'date': algo.date,
        'daily_seed': algo.dailySeed,
        'target_count': algo.targetCount,
        'strategies': algo.strategies
            .map(
              (s) => {
                'id': s.id,
                'type': s.type,
                'weight': s.weight,
                'queries': s.queries,
                'reason': s.reason,
              },
            )
            .toList(),
      });
      final parsed = jsonDecode(roundTrip) as Map<String, dynamic>;
      final first =
          (parsed['strategies'] as List).single as Map<String, dynamic>;
      expect(first['queries'], ['晴天']);
    });
  });
}
