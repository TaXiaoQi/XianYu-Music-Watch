import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_provider.dart';
import '../core/app_http.dart' show appRequest;
import '../core/application_logger.dart';
import '../core/json_parse.dart';
import '../core/settings.dart';
import '../i18n/i18n.dart';
import '../player/player_provider.dart';
import '../plugin/plugin_catalog.dart';
import '../plugin/plugin_engine.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import '../rust/api.dart';

// ─── 算法 DSL 模型（与服务端 recommend.rs 对齐，移植自移动端） ───────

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
        final strategies = (r['strategies'] as List? ?? const [])
            .map((e) => e as Map<String, dynamic>)
            .map(
              (e) => DailyRecommendStrategy(
                id: (e['id'] as String?) ?? '',
                type: (e['type'] as String?) ?? '',
                weight: (e['weight'] as num?)?.toDouble() ?? 0,
                queries: (e['queries'] as List? ?? const [])
                    .map((q) => q.toString())
                    .toList(),
                reason: (e['reason'] as String?) ?? '',
              ),
            )
            .toList();
        final exclusions = (r['exclusions'] as List? ?? const [])
            .map((e) => e as Map<String, dynamic>)
            .map(
              (e) => (
                title: (e['title'] as String?) ?? '',
                artist: (e['artist'] as String?) ?? '',
              ),
            )
            .toList();
        return DailyRecommendAlgorithm(
          raw: j,
          date: (r['date'] as String?) ?? '',
          dailySeed: (r['daily_seed'] as num?)?.toInt() ?? 0,
          targetCount: (r['target_count'] as num?)?.toInt() ?? 30,
          strategies: strategies,
          exclusions: exclusions,
          topArtistNames: (r['top_artist_names'] as List? ?? const [])
              .map((e) => e.toString())
              .toList(),
        );
      }
    } catch (_) {
      // native 库未加载或 Core 解析失败：走本地 fallback
    }
    // 本地 fallback：与 Core parse_dsl 语义对齐的原始实现。
    final strategies = (j['strategies'] as List? ?? const [])
        .map((e) => e as Map<String, dynamic>)
        .map(
          (e) => DailyRecommendStrategy(
            id: (e['id'] as String?) ?? '',
            type: (e['type'] as String?) ?? '',
            weight: (e['weight'] as num?)?.toDouble() ?? 0,
            queries: (e['queries'] as List? ?? const [])
                .map((q) => q.toString().trim())
                .where((q) => q.isNotEmpty)
                .toList(),
            reason: (e['reason'] as String?) ?? '',
          ),
        )
        .where((s) => s.queries.isNotEmpty && s.weight > 0)
        .toList();
    if (strategies.isEmpty) {
      throw FormatException(tr('算法数据无效'));
    }
    final exclusions =
        ((j['exclusions'] as Map<String, dynamic>?)?['songs'] as List? ??
                const [])
            .map((e) => e as Map<String, dynamic>)
            .map(
              (e) => (
                title: (e['title'] as String?) ?? '',
                artist: (e['artist'] as String?) ?? '',
              ),
            )
            .toList();
    final profile = j['profile'] as Map<String, dynamic>?;
    final topArtists = (profile?['top_artists'] as List? ?? const [])
        .map((e) => e as Map<String, dynamic>)
        .map((e) => (e['name'] as String?) ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
    return DailyRecommendAlgorithm(
      raw: j,
      date: (j['date'] as String?) ?? '',
      dailySeed: (j['daily_seed'] as num?)?.toInt() ?? 0,
      targetCount: (j['target_count'] as num?)?.toInt() ?? 30,
      strategies: strategies,
      exclusions: exclusions,
      topArtistNames: topArtists.take(3).toList(),
    );
  }
}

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
    return song['img'] as String?;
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

// ─── 常量 ────────────────────────────────────────────────────────

const _searchLimit = 20;
const _searchConcurrency = 4;
const _maxCandidates = 90;
const _minDurationMs = 45000;
const _cacheKey = 'daily_recommend_v3';

// ─── 工具函数（与桌面端 dailyRecommend.ts 对齐） ─────────────────

int _imul(int a, int b) => ((a * b) & 0xFFFFFFFF).toSigned(32);

double Function() _mulberry32(int seed) {
  var a = seed.toUnsigned(32);
  return () {
    a = (a + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = a.toSigned(32);
    t = _imul(t ^ (t >>> 15), t | 1);
    t = (t + _imul(t ^ (t >>> 7), t | 61)) ^ t;
    return ((t ^ (t >>> 14)) & 0xFFFFFFFF) / 4294967296;
  };
}

String _normalizeText(String input) {
  // 强归一单点实现在 Rust core（match_norm::strong_norm），失败回退本地实现。
  try {
    return strongNorm(text: input);
  } catch (_) {
    // 测试环境或 native 库未加载：本地实现
  }
  var s = input.toLowerCase();
  s = s.replaceAll(RegExp(r'[（(【\[][^）)】\]]*[）)】\]]'), '');
  s = s.replaceAll(RegExp(r"[\s'’`·・~～!！?？.。,，、]"), '');
  return s.trim();
}

String _firstArtist(String artist) {
  // 主唱拆分单点实现在 Rust core（match_norm::first_artist），失败回退本地实现。
  try {
    return firstArtist(artist: artist);
  } catch (_) {
    // 测试环境或 native 库未加载：本地实现
  }
  final parts = artist.split(RegExp(r'[/、,&]'));
  return parts.isEmpty ? '' : parts.first.trim();
}

String _localDateKey() {
  // 本地日期键单点实现在 Rust core（recommend::local_date_key_at_millis），
  // 失败回退本地实现。
  try {
    final key = localDateKeyAtMillis(
      epochMs: DateTime.now().millisecondsSinceEpoch,
    );
    if (key.isNotEmpty) return key;
  } catch (_) {
    // 测试环境或 native 库未加载：本地实现
  }
  final now = DateTime.now();
  return '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';
}

/// 用 Core shuffle_picked 对索引洗牌并按序取回（Core 优先，失败回退
/// 本地 _mulberry32 Fisher-Yates）。
List<T> _shuffleViaCore<T>(List<T> items, int seed, {int? take}) {
  try {
    final indices = List<int>.generate(items.length, (i) => i);
    final out = shufflePicked(
      itemsJson: jsonEncode(indices),
      seed: seed,
      count: take ?? items.length,
    );
    if (out != null) {
      final arr = decodeJsonList(out).cast<int>();
      return [for (final i in arr) items[i]];
    }
  } catch (_) {
    // 测试环境或 native 库未加载：本地实现
  }
  final rand = _mulberry32(seed);
  final pool = List<T>.from(items);
  for (var i = pool.length - 1; i > 0; i--) {
    final j = (rand() * (i + 1)).floor();
    final tmp = pool[i];
    pool[i] = pool[j];
    pool[j] = tmp;
  }
  return pool;
}

// ─── 算法执行 ────────────────────────────────────────────────────

class _PluginSearchTask {
  final DailyRecommendStrategy strategy;
  final String query;
  final PluginSource plugin;
  const _PluginSearchTask(this.strategy, this.query, this.plugin);
}

typedef _Collected = ({DailyRecommendItem item, double score});

Future<List<DailyRecommendItem>> _executeAlgorithm(
  DailyRecommendAlgorithm algorithm,
  PluginEngine engine,
  List<PluginSource> pluginSources,
) async {
  final exclusionSet = <String>{};
  for (final e in algorithm.exclusions) {
    if (e.title.isEmpty) continue;
    // 排除键单点实现在 Rust core（recommend_exclusion_key），失败回退本地组合。
    try {
      exclusionSet.add(recommendExclusionKey(title: e.title, artist: e.artist));
    } catch (_) {
      // 测试环境或 native 库未加载：本地实现
      exclusionSet.add(
        '${_normalizeText(e.title)}|${_normalizeText(_firstArtist(e.artist))}',
      );
    }
  }

  final enabledPlugins = pluginSources.where((s) => s.enabled).toList();
  final playable = <PluginSource>[];
  for (final p in enabledPlugins) {
    if (await engine.canPlayMusic(p)) playable.add(p);
  }
  final collected = <_Collected>[];
  if (playable.isEmpty) return const [];
  await _searchAll(engine, algorithm, playable, exclusionSet, collected);

  final best = <String, _Collected>{};
  for (final c in collected) {
    final key = c.item.dedupKey;
    if (key == null) continue;
    final prev = best[key];
    if (prev == null || c.score > prev.score) best[key] = c;
  }

  final candidates = best.values.map((v) => v.item).toList();
  return _shuffleViaCore(candidates, algorithm.dailySeed, take: _maxCandidates);
}

Future<void> _searchAll(
  PluginEngine engine,
  DailyRecommendAlgorithm algorithm,
  List<PluginSource> plugins,
  Set<String> exclusionSet,
  List<_Collected> collected,
) async {
  final tasks = <_PluginSearchTask>[];
  var slot = 0;
  for (final strategy in algorithm.strategies) {
    for (final q in strategy.queries) {
      tasks.add(
        _PluginSearchTask(strategy, q, plugins[(slot++) % plugins.length]),
      );
    }
  }

  var cursor = 0;
  Future<void> worker() async {
    while (cursor < tasks.length) {
      final task = tasks[cursor++];
      try {
        final results = await _searchPlugin(engine, task.plugin, task.query);
        for (var rank = 0; rank < results.length; rank++) {
          final r = results[rank];
          final item = _fromPluginResult(task.plugin, r, task.strategy);
          if (!_accept(
            item,
            durationMs: item.durationMs,
            exclusionSet: exclusionSet,
          )) {
            continue;
          }
          collected.add((
            item: item,
            score: task.strategy.weight * 0.6 + (1 - rank / _searchLimit) * 0.4,
          ));
        }
      } catch (e) {
        AppLog.debug('home', '推荐候选搜索失败: $e');
      }
    }
  }

  final workerCount = math.min(_searchConcurrency, tasks.length);
  await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
}

Future<List<PluginSearchResult>> _searchPlugin(
  PluginEngine engine,
  PluginSource plugin,
  String keyword,
) async {
  if (plugin.format.usesMfSandbox) {
    return PluginCatalogService(engine, [
      plugin,
    ]).searchMusic(plugin, keyword, limit: _searchLimit);
  }
  final sourceKeys = plugin.sources.isEmpty
      ? <String>['default']
      : plugin.sources;
  final merged = <PluginSearchResult>[];
  for (final key in sourceKeys) {
    try {
      merged.addAll(
        await engine.searchInPlugin(plugin, key, keyword, limit: _searchLimit),
      );
    } catch (e) {
      AppLog.debug('home', '${plugin.name}/$key 搜索失败: $e');
    }
  }
  return merged;
}

DailyRecommendItem _fromPluginResult(
  PluginSource plugin,
  PluginSearchResult r,
  DailyRecommendStrategy strategy,
) {
  return DailyRecommendItem(
    song: r.toJson(),
    reason: strategy.reason,
    strategyId: strategy.id,
    pluginId: plugin.id,
    pluginFormat: plugin.format.value,
  );
}

bool _accept(
  DailyRecommendItem item, {
  required int durationMs,
  required Set<String> exclusionSet,
}) {
  if (item.title.isEmpty || item.artist.isEmpty) return false;
  if (durationMs > 0 && durationMs < _minDurationMs) return false;
  final key = item.dedupKey;
  if (key == null) return false;
  if (exclusionSet.contains(key)) return false;
  return true;
}

List<DailyRecommendItem> _pickBatch(
  List<DailyRecommendItem> candidates,
  DailyRecommendAlgorithm algorithm,
  int batch,
) {
  // 种子规则单点实现在 Rust core（recommend::pick_batch_seed），失败回退本地运算。
  int seed;
  try {
    seed = pickBatchSeed(dailySeed: algorithm.dailySeed, batch: batch);
  } catch (_) {
    // 测试环境或 native 库未加载：本地实现
    seed = algorithm.dailySeed + batch * 7919;
  }
  return _shuffleViaCore(
    candidates,
    seed,
    take: math.max(1, algorithm.targetCount),
  );
}

// ─── 当日缓存 ────────────────────────────────────────────────────

class _DailyCache {
  final String ciyuanxiId;
  final String date;
  final int batch;
  final DailyRecommendAlgorithm algorithm;
  final List<DailyRecommendItem> candidates;
  const _DailyCache({
    required this.ciyuanxiId,
    required this.date,
    required this.batch,
    required this.algorithm,
    required this.candidates,
  });

  Map<String, dynamic> toJson() => {
    'ciyuanxiId': ciyuanxiId,
    'date': date,
    'batch': batch,
    'algorithm': algorithm.raw,
    'candidates': [
      for (final c in candidates)
        {
          'song': c.song,
          'reason': c.reason,
          'strategyId': c.strategyId,
          'pluginId': c.pluginId,
          'pluginFormat': c.pluginFormat,
        },
    ],
  };

  static _DailyCache? fromJson(Map<String, dynamic> j) {
    final algoRaw = j['algorithm'];
    if (algoRaw is! Map<String, dynamic>) return null;
    final DailyRecommendAlgorithm algorithm;
    try {
      algorithm = DailyRecommendAlgorithm.fromJson(algoRaw);
    } catch (_) {
      // 解析兜底：缓存算法结构异常按无缓存处理
      return null;
    }
    final candidates = (j['candidates'] as List? ?? const [])
        .map((e) => e as Map<String, dynamic>)
        .map(
          (e) => DailyRecommendItem(
            song: (e['song'] as Map?)?.cast<String, dynamic>() ?? const {},
            reason: (e['reason'] as String?) ?? '',
            strategyId: (e['strategyId'] as String?) ?? '',
            pluginId: (e['pluginId'] as String?) ?? '',
            pluginFormat: e['pluginFormat'] as String? ?? 'musicfree',
          ),
        )
        .where((c) => c.song.isNotEmpty && c.pluginId.isNotEmpty)
        .toList();
    if (candidates.isEmpty) return null;
    return _DailyCache(
      ciyuanxiId: (j['ciyuanxiId'] as String?) ?? '',
      date: (j['date'] as String?) ?? '',
      batch: (j['batch'] as num?)?.toInt() ?? 0,
      algorithm: algorithm,
      candidates: candidates,
    );
  }
}

Future<_DailyCache?> _loadCache() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey);
    if (raw == null || raw.isEmpty) return null;
    return _DailyCache.fromJson(decodeJsonMap(raw));
  } catch (e) {
    AppLog.warn('home', '读取每日推荐缓存失败: $e');
    return null;
  }
}

Future<void> _saveCache(_DailyCache cache) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey, jsonEncode(cache.toJson()));
  } catch (e) {
    AppLog.warn('home', '写入每日推荐缓存失败: $e');
  }
}

Future<void> clearDailyRecommendCache() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey);
  } catch (e) {
    AppLog.debug('home', '清理每日推荐缓存失败: $e');
  }
}

// ─── 网易云缺省元数据补齐 ─────────────────────────────────────────

String? _wySongId(Map<String, dynamic> song) {
  final id = (song['songmid'] ?? song['songId'] ?? song['id'] ?? '')
      .toString()
      .trim();
  if (RegExp(r'^\d+$').hasMatch(id) && id != '0') return id;
  return null;
}

typedef _WyTrackPatch = ({String coverUrl, int durationMs});

Future<Map<String, _WyTrackPatch>> _fetchWyTrackMeta(List<String> ids) async {
  final result = <String, _WyTrackPatch>{};
  final all = ids.where((id) => RegExp(r'^\d+$').hasMatch(id)).toList();
  if (all.isEmpty) return result;

  try {
    final payload = jsonEncode({
      'c': '[${all.map((id) => '{"id":$id}').join(',')}]',
      'ids': '[${all.join(',')}]',
    });
    final encRaw = await hostWeapiEncrypt(payload: payload);
    final enc = decodeJsonMap(encRaw);
    final params = enc['params']?.toString() ?? '';
    final encSecKey = enc['encSecKey']?.toString() ?? '';
    if (params.isEmpty || encSecKey.isEmpty) return result;

    final body =
        'params=${Uri.encodeComponent(params)}'
        '&encSecKey=${Uri.encodeComponent(encSecKey)}';

    final resp = await appRequest(
      'POST',
      Uri.parse('https://music.163.com/weapi/v3/song/detail'),
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded',
        'User-Agent':
            'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/60.0.3112.90 Safari/537.36',
        'Origin': 'https://music.163.com',
        'Referer': 'https://music.163.com/',
      },
      body: body,
    ).timeout(const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 400) return result;
    final text = await resp.transform(utf8.decoder).join();
    final data = jsonDecode(text);
    if (data is! Map || data['code'] != 200) return result;
    final songs = data['songs'];
    if (songs is! List) return result;
    for (final s in songs) {
      if (s is! Map) continue;
      final id = (s['id'] ?? '').toString();
      if (!RegExp(r'^\d+$').hasMatch(id)) continue;
      final al = s['al'] is Map
          ? (s['al'] as Map).cast<String, dynamic>()
          : null;
      final album = s['album'] is Map
          ? (s['album'] as Map).cast<String, dynamic>()
          : null;
      final img =
          (al?['picUrl'] as String?) ?? (album?['picUrl'] as String?) ?? '';
      if (img.isEmpty) continue;
      final dtRaw = s['dt'] ?? s['duration'];
      final dur = dtRaw is num && dtRaw > 0 ? dtRaw.toInt() : 0;
      result[id] = (coverUrl: img, durationMs: dur);
    }
  } catch (e) {
    AppLog.debug('home', '获取网易云歌曲元信息失败: $e');
  }
  return result;
}

// ─── Provider ────────────────────────────────────────────────────

final dailyRecommendProvider =
    AsyncNotifierProvider<DailyRecommendNotifier, DailyRecommendState>(
      DailyRecommendNotifier.new,
    );

class DailyRecommendNotifier extends AsyncNotifier<DailyRecommendState> {
  @override
  Future<DailyRecommendState> build() async {
    final auth = ref.watch(authProvider);
    final ciyuanxiId = auth.user?.ciyuanxiId?.trim() ?? '';
    if (ciyuanxiId.isEmpty) {
      await clearDailyRecommendCache();
      return const DailyRecommendState(loggedIn: false);
    }

    final today = _localDateKey();
    final cached = await _loadCache();
    if (cached != null &&
        cached.ciyuanxiId == ciyuanxiId &&
        cached.date == today) {
      final items = _pickBatch(
        cached.candidates,
        cached.algorithm,
        cached.batch,
      );
      unawaited(_backfillWyCovers(items));
      return DailyRecommendState(
        items: items,
        algorithm: cached.algorithm,
        batch: cached.batch,
      );
    }

    final pluginSources = ref.watch(pluginManagerProvider).sources;
    if (!pluginSources.any((s) => s.enabled)) {
      return const DailyRecommendState();
    }

    final data = await ref.read(authProvider.notifier).requestAction(
      'get_daily_recommend',
      {'ciyuanxi_id': ciyuanxiId},
    );
    final algorithm = DailyRecommendAlgorithm.fromJson(data);
    final engine = await ref.read(pluginEngineProvider.future);
    final candidates = await _executeAlgorithm(
      algorithm,
      engine,
      pluginSources,
    );
    if (candidates.isNotEmpty) {
      await _saveCache(
        _DailyCache(
          ciyuanxiId: ciyuanxiId,
          date: today,
          batch: 0,
          algorithm: algorithm,
          candidates: candidates,
        ),
      );
    }
    final items = _pickBatch(candidates, algorithm, 0);
    unawaited(_backfillWyCovers(items));
    return DailyRecommendState(items: items, algorithm: algorithm);
  }

  Future<void> _backfillWyCovers(List<DailyRecommendItem> items) async {
    try {
      final engine = await ref.read(pluginEngineProvider.future);
      final pluginSources = await engine.store.loadSources();
      final wyIds = <String>{
        for (final p in pluginSources)
          if (p.enabled && lxPlatformCodeOf(p) == 'wy') p.id,
      };
      if (wyIds.isEmpty) return;

      final pending = <DailyRecommendItem>[];
      final ids = <String>[];
      final seen = <String>{};
      for (final it in items) {
        if (!usesMfSandboxValue(it.pluginFormat)) {
          continue;
        }
        if (!wyIds.contains(it.pluginId)) continue;
        final cover = it.coverUrl;
        if (cover != null && cover.isNotEmpty) continue;
        final id = _wySongId(it.song);
        if (id == null || !seen.add(id)) continue;
        pending.add(it);
        ids.add(id);
      }
      if (pending.isEmpty) return;

      final patches = await _fetchWyTrackMeta(ids);
      if (patches.isEmpty) return;

      var changed = false;
      for (final it in pending) {
        final id = _wySongId(it.song);
        if (id == null) continue;
        final p = patches[id];
        if (p == null) continue;
        if (p.coverUrl.isNotEmpty) {
          it.song['coverUrl'] = p.coverUrl;
          changed = true;
        }
        if (it.durationMs <= 0 && p.durationMs > 0) {
          it.song['durationMs'] = p.durationMs;
          it.song['dt'] = p.durationMs;
          final sec = p.durationMs ~/ 1000;
          final mm = (sec ~/ 60).toString().padLeft(2, '0');
          final ss = (sec % 60).toString().padLeft(2, '0');
          it.song['interval'] = '$mm:$ss';
          changed = true;
        }
      }
      if (!changed || state is! AsyncData) return;
      final cur = state.valueOrNull;
      if (cur == null) return;
      state = AsyncData(
        DailyRecommendState(
          items: cur.items,
          algorithm: cur.algorithm,
          batch: cur.batch,
          loggedIn: cur.loggedIn,
        ),
      );
    } catch (e) {
      AppLog.debug('home', '补齐网易云封面/时长失败: $e');
    }
  }

  Future<void> refresh() async {
    final ciyuanxiId = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
    if (ciyuanxiId.isEmpty) return;
    final today = _localDateKey();
    final cached = await _loadCache();
    if (cached == null ||
        cached.ciyuanxiId != ciyuanxiId ||
        cached.date != today) {
      state = const AsyncLoading();
      state = await AsyncValue.guard(build);
      return;
    }
    final nextBatch = cached.batch + 1;
    await _saveCache(
      _DailyCache(
        ciyuanxiId: ciyuanxiId,
        date: today,
        batch: nextBatch,
        algorithm: cached.algorithm,
        candidates: cached.candidates,
      ),
    );
    state = AsyncData(
      DailyRecommendState(
        items: _pickBatch(cached.candidates, cached.algorithm, nextBatch),
        algorithm: cached.algorithm,
        batch: nextBatch,
      ),
    );
  }

  Future<void> play(int index) async {
    final st = state.valueOrNull;
    if (st == null || index < 0 || index >= st.items.length) return;
    final quality =
        ref.read(settingsProvider).valueOrNull?.onlineQuality ?? '320k';
    final queue = st.items.map((it) => it.toQueueItem(quality)).toList();
    await ref.read(playerProvider.notifier).playQueue(queue, startIndex: index);
  }
}
