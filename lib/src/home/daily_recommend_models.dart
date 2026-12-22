part of 'daily_recommend.dart';

// ─── 算法 DSL 模型（与服务端 recommend.rs 对齐，移植自移动端） ───────

/// 每日推荐算法策略项。
class DailyRecommendStrategy {
  final String id;
  final String type;
  final double weight;
  final List<String> queries;
  final String reason;
  const DailyRecommendStrategy({
    required this.id,
    required this.type,
    required this.weight,
    required this.queries,
    required this.reason,
  });
}

/// 每日推荐 DSL 算法模型与解析。
class DailyRecommendAlgorithm {
  final Map<String, dynamic> raw;
  final String date;
  final int dailySeed;
  final int targetCount;
  final List<DailyRecommendStrategy> strategies;
  final List<({String title, String artist})> exclusions;
  final List<String> topArtistNames;
  const DailyRecommendAlgorithm({
    required this.raw,
    required this.date,
    required this.dailySeed,
    required this.targetCount,
    required this.strategies,
    required this.exclusions,
    required this.topArtistNames,
  });

  factory DailyRecommendAlgorithm.fromJson(Map<String, dynamic> j) {
    // Core 优先：单点实现在 Rust core（parse_recommend_dsl），返回已按
    // 本地语义归一化的 JSON；Rust 不可用或解析失败时回退本地实现。
    try {
      final rustJson = parseRecommendDsl(json: jsonEncode(j));
      if (rustJson != null) {
        final r = decodeJsonMap(rustJson);
        final strategies = (jsonListOrNull(r['strategies']) ?? const [])
            .map(asJsonMap)
            .map(
              (e) => DailyRecommendStrategy(
                id: jsonStringOrNull(e['id']) ?? '',
                type: jsonStringOrNull(e['type']) ?? '',
                weight: jsonNumOrNull(e['weight'])?.toDouble() ?? 0,
                queries: (jsonListOrNull(e['queries']) ?? const [])
                    .map((q) => q.toString())
                    .toList(),
                reason: jsonStringOrNull(e['reason']) ?? '',
              ),
            )
            .toList();
        final exclusions = (jsonListOrNull(r['exclusions']) ?? const [])
            .map(asJsonMap)
            .map(
              (e) => (
                title: jsonStringOrNull(e['title']) ?? '',
                artist: jsonStringOrNull(e['artist']) ?? '',
              ),
            )
            .toList();
        return DailyRecommendAlgorithm(
          raw: j,
          date: jsonStringOrNull(r['date']) ?? '',
          dailySeed: jsonNumOrNull(r['daily_seed'])?.toInt() ?? 0,
          targetCount: jsonNumOrNull(r['target_count'])?.toInt() ?? 30,
          strategies: strategies,
          exclusions: exclusions,
          topArtistNames: (jsonListOrNull(r['top_artist_names']) ?? const [])
              .map((e) => e.toString())
              .toList(),
        );
      }
    } catch (_) {
      // native 库未加载或 Core 解析失败：走本地 fallback
    }
    // 本地 fallback：与 Core parse_dsl 语义对齐的原始实现。
    final strategies = (jsonListOrNull(j['strategies']) ?? const [])
        .map(asJsonMap)
        .map(
          (e) => DailyRecommendStrategy(
            id: jsonStringOrNull(e['id']) ?? '',
            type: jsonStringOrNull(e['type']) ?? '',
            weight: jsonNumOrNull(e['weight'])?.toDouble() ?? 0,
            queries: (jsonListOrNull(e['queries']) ?? const [])
                .map((q) => q.toString().trim())
                .where((q) => q.isNotEmpty)
                .toList(),
            reason: jsonStringOrNull(e['reason']) ?? '',
          ),
        )
        .where((s) => s.queries.isNotEmpty && s.weight > 0)
        .toList();
    if (strategies.isEmpty) {
      throw FormatException(tr('算法数据无效'));
    }
    final exclusions =
        (jsonListOrNull(asJsonMapOrNull(j['exclusions'])?['songs']) ?? const [])
            .map(asJsonMap)
            .map(
              (e) => (
                title: jsonStringOrNull(e['title']) ?? '',
                artist: jsonStringOrNull(e['artist']) ?? '',
              ),
            )
            .toList();
    final profile = asJsonMapOrNull(j['profile']);
    final topArtists = (jsonListOrNull(profile?['top_artists']) ?? const [])
        .map(asJsonMap)
        .map((e) => jsonStringOrNull(e['name']) ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
    return DailyRecommendAlgorithm(
      raw: j,
      date: jsonStringOrNull(j['date']) ?? '',
      dailySeed: jsonNumOrNull(j['daily_seed'])?.toInt() ?? 0,
      targetCount: jsonNumOrNull(j['target_count'])?.toInt() ?? 30,
      strategies: strategies,
      exclusions: exclusions,
      topArtistNames: topArtists.take(3).toList(),
    );
  }
}

/// 每日推荐条目（歌曲、理由、来源与出队信息）。
class DailyRecommendItem {
  final Map<String, dynamic> song;
  final String reason;
  final String strategyId;
  final String pluginId;
  final String pluginFormat;

  const DailyRecommendItem({
    required this.song,
    required this.reason,
    required this.strategyId,
    required this.pluginId,
    this.pluginFormat = 'musicfree',
  });

  String get title => (song['name'] as Object?)?.toString() ?? '';
  String get artist => (song['singer'] as Object?)?.toString() ?? '';
  String get album => (song['albumName'] as Object?)?.toString() ?? '';
  String? get coverUrl {
    final resolved = resolveSongCoverUrl(song);
    if (resolved != null && resolved.isNotEmpty) return resolved;
    return jsonStringOrNull(song['img']);
  }

  int get durationMs =>
      parseIntervalMs((song['interval'] as Object?)?.toString() ?? '');

  String? get dedupKey {
    // 可空去重键单点实现在 Rust core（recommend_dedup_key），失败回退本地实现。
    try {
      return recommendDedupKey(title: title, artist: artist);
    } catch (_) {
      // 测试环境或 native 库未加载：本地实现
    }
    final normTitle = _normalizeText(title);
    final normArtist = _normalizeText(_firstArtist(artist));
    if (normTitle.isEmpty || normArtist.isEmpty) return null;
    return '$normTitle|$normArtist';
  }

  QueueItem toQueueItem(String quality) {
    final isMf = usesMfSandboxValue(pluginFormat);
    final src = song['source']?.toString() ?? '';
    final mid = song['songmid']?.toString() ?? '';
    return QueueItem(
      path: isMf ? 'plugin://$pluginId/$mid' : 'lx://$src/$mid',
      title: title,
      artist: artist,
      album: album,
      coverUrl: coverUrl,
      onlineSongJson: jsonEncode({
        'pluginId': pluginId,
        'format': pluginFormat,
        if (!isMf) 'source': src,
        'musicInfo': song,
      }),
      onlineQuality: quality,
      source: isMf ? null : src,
      onlineInfoJson: isMf ? null : jsonEncode(song),
      fromDailyRecommend: true,
    );
  }
}

/// 每日推荐页面状态快照。
class DailyRecommendState {
  final bool loggedIn;
  final List<DailyRecommendItem> items;
  final DailyRecommendAlgorithm? algorithm;
  final int batch;
  const DailyRecommendState({
    this.loggedIn = true,
    this.items = const [],
    this.algorithm,
    this.batch = 0,
  });
}
