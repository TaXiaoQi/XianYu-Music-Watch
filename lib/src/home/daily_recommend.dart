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

part 'daily_recommend_cache.dart';
part 'daily_recommend_models.dart';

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

// ─── Provider ────────────────────────────────────────────────────

final dailyRecommendProvider =
    AsyncNotifierProvider<DailyRecommendNotifier, DailyRecommendState>(
      DailyRecommendNotifier.new,
    );

/// 每日推荐控制器：候选池搜索、算法选曲、缓存与播放。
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
