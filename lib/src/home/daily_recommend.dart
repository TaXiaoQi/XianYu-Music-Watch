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
const _searchConcurrency = 8;
const _maxCandidates = 300;
const _minDurationMs = 45000;
const _cacheKey = 'daily_recommend_v4';
const _searchTimeout = Duration(seconds: 6);
const _collectBudget = Duration(seconds: 12);
const _scoreTimeout = Duration(seconds: 15);

// ─── 工具函数 ────────────────────────────────────────────────────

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

// ─── 候选收集与服务端统一打分 ────────────────────────────────────

class _PluginSearchTask {
  final DailyRecommendStrategy strategy;
  final String query;
  final PluginSource plugin;
  const _PluginSearchTask(this.strategy, this.query, this.plugin);
}

typedef _Collected = ({
  DailyRecommendItem item,
  DailyRecommendStrategy strategy,
  String source,
  String sourceId,
  int rank,
});

String _candidateSource(PluginSource plugin, Map<String, dynamic> song) {
  if (plugin.format.usesMfSandbox) return plugin.id;
  final src = song['source']?.toString().trim() ?? '';
  if (src.isNotEmpty) return src;
  return lxPlatformCodeOf(plugin) ?? plugin.id;
}

String _candidateSourceId(Map<String, dynamic> song) {
  for (final key in const ['songmid', 'id', 'songId']) {
    final v = song[key]?.toString().trim() ?? '';
    if (v.isNotEmpty) return v;
  }
  return '';
}

int _candidateDurationMs(DailyRecommendItem item) {
  if (item.durationMs > 0) return item.durationMs;
  for (final key in const ['durationMs', 'dt', 'duration']) {
    final v = item.song[key];
    if (v is num && v > 0) return v.toInt();
  }
  return 0;
}

String _clip(String s, int maxLen) =>
    s.length <= maxLen ? s : s.substring(0, maxLen);

String _candidateKey(
  String songName,
  String singer,
  String sourceId,
  String strategyId,
) => '$songName\u001F$singer\u001F$sourceId\u001F$strategyId';

Future<List<_Collected>> _collectCandidates(
  DailyRecommendAlgorithm algorithm,
  PluginEngine engine,
  List<PluginSource> pluginSources,
) async {
  final enabledPlugins = pluginSources.where((s) => s.enabled).toList();
  if (enabledPlugins.isEmpty) return const [];
  // 不再前置逐个探活：搜索成功即视为可用，避免串行加载/探测阻塞主链路。
  final collected = <_Collected>[];
  await _searchAll(engine, algorithm, enabledPlugins, collected);
  final snapshot = List<_Collected>.of(collected);
  if (snapshot.length > _maxCandidates) {
    return snapshot.sublist(0, _maxCandidates);
  }
  return snapshot;
}

Future<void> _searchAll(
  PluginEngine engine,
  DailyRecommendAlgorithm algorithm,
  List<PluginSource> plugins,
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
  if (tasks.isEmpty) return;

  final deadline = DateTime.now().add(_collectBudget);
  var cursor = 0;
  Future<void> worker() async {
    while (cursor < tasks.length && DateTime.now().isBefore(deadline)) {
      final task = tasks[cursor++];
      try {
        final results = await _searchPlugin(engine, task.plugin, task.query);
        if (!DateTime.now().isBefore(deadline)) break;
        for (var rank = 0; rank < results.length; rank++) {
          final r = results[rank];
          final item = _fromPluginResult(task.plugin, r, task.strategy);
          if (!_accept(item, durationMs: item.durationMs)) continue;
          collected.add((
            item: item,
            strategy: task.strategy,
            source: _candidateSource(task.plugin, item.song),
            sourceId: _candidateSourceId(item.song),
            rank: rank,
          ));
        }
      } catch (e) {
        AppLog.debug('home', '推荐候选搜索失败: $e');
      }
    }
  }

  final workerCount = math.min(_searchConcurrency, tasks.length);
  final budget = Completer<void>();
  final timer = Timer(_collectBudget, () {
    if (!budget.isCompleted) budget.complete();
  });
  try {
    await Future.any([
      Future.wait([for (var i = 0; i < workerCount; i++) worker()]),
      budget.future,
    ]);
  } finally {
    timer.cancel();
  }
}

Future<List<PluginSearchResult>> _searchPlugin(
  PluginEngine engine,
  PluginSource plugin,
  String keyword,
) async {
  if (plugin.format.usesMfSandbox) {
    return PluginCatalogService(
      engine,
      [plugin],
    ).searchMusic(plugin, keyword, limit: _searchLimit).timeout(_searchTimeout);
  }
  final sourceKeys = plugin.sources.isEmpty
      ? <String>['default']
      : plugin.sources;
  // 同一插件的多个音源并行搜索，各自 6s 超时；超时/失败只丢弃该音源结果。
  final groups = await Future.wait([
    for (final key in sourceKeys)
      () async {
        try {
          return await engine
              .searchInPlugin(plugin, key, keyword, limit: _searchLimit)
              .timeout(_searchTimeout);
        } catch (e) {
          AppLog.debug('home', '${plugin.name}/$key 搜索失败: $e');
          return const <PluginSearchResult>[];
        }
      }(),
  ]);
  return [for (final group in groups) ...group];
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

bool _accept(DailyRecommendItem item, {required int durationMs}) {
  if (item.title.isEmpty || item.artist.isEmpty) return false;
  if (durationMs > 0 && durationMs < _minDurationMs) return false;
  return true;
}

int _releaseNumToSeconds(int n) {
  if (n <= 0) return 0;
  if (n > 100000000000) return n ~/ 1000;
  if (n >= 1900 && n <= 2100) {
    return DateTime.utc(n).millisecondsSinceEpoch ~/ 1000;
  }
  if (n >= 946684800) return n;
  return 0;
}

/// 从候选原始 song Map 中提取发行时间（UTC epoch 秒；无裸类型强转，缺失返回 0）。
int _extractReleaseTs(Object? rawSong) {
  if (rawSong is! Map) return 0;
  const keys = <String>[
    'publishTime',
    'publish_time',
    'releaseDate',
    'release_date',
    'releaseTime',
    'release_time',
    'date',
    'year',
  ];
  for (final k in keys) {
    final v = rawSong[k];
    if (v is num) {
      final ts = _releaseNumToSeconds(v.toInt());
      if (ts > 0) return ts;
    } else if (v is String) {
      final s = v.trim();
      final n = int.tryParse(s);
      if (n != null) {
        final ts = _releaseNumToSeconds(n);
        if (ts > 0) return ts;
      } else {
        final m = RegExp(
          r'(\d{4})[年\-/.](\d{1,2})[月\-/.](\d{1,2})',
        ).firstMatch(s);
        if (m != null) {
          final y = int.tryParse(m.group(1) ?? '') ?? 0;
          final mo = int.tryParse(m.group(2) ?? '') ?? 0;
          final d = int.tryParse(m.group(3) ?? '') ?? 0;
          if (y >= 1900 &&
              y <= 2100 &&
              mo >= 1 &&
              mo <= 12 &&
              d >= 1 &&
              d <= 31) {
            return DateTime.utc(y, mo, d).millisecondsSinceEpoch ~/ 1000;
          }
        }
      }
    }
  }
  return 0;
}

Map<String, dynamic> _candidatePayload(_Collected c) {
  final payload = <String, dynamic>{
    'song_name': _clip(c.item.title, 200),
    'singer': _clip(c.item.artist, 200),
    'album': c.item.album,
    'duration_ms': _candidateDurationMs(c.item),
    'cover_url': c.item.coverUrl ?? '',
    'source': c.source,
    'source_id': _clip(c.sourceId, 128),
    'strategy_id': _clip(c.strategy.id, 32),
    'rank': c.rank,
    'weight': c.strategy.weight,
  };
  final releaseTs = _extractReleaseTs(c.item.song);
  if (releaseTs > 0) payload['release_ts'] = releaseTs;
  return payload;
}

/// 将候选按收集顺序提交服务端 score_daily_recommend，并按服务端
/// 返回的 items 顺序无损映射回本地播放对象（不排序/去重/洗牌）。
Future<List<DailyRecommendItem>> _scoreCandidatesOnServer(
  AuthNotifier authNotifier,
  String ciyuanxiId,
  DailyRecommendAlgorithm algorithm,
  List<_Collected> candidates,
) async {
  if (candidates.isEmpty) return const [];
  final payloads = <Map<String, dynamic>>[
    for (final c in candidates) _candidatePayload(c),
  ];
  final limit = math.min(50, math.max(1, algorithm.targetCount));
  final data = await authNotifier
      .requestAction('score_daily_recommend', {
        'ciyuanxi_id': ciyuanxiId,
        'limit': limit,
        'include_pool': false,
        'candidates': payloads,
      })
      .timeout(_scoreTimeout);

  final byFull = <String, List<DailyRecommendItem>>{};
  final byTitleArtist = <String, List<DailyRecommendItem>>{};
  for (final c in candidates) {
    final name = _clip(c.item.title, 200);
    final singer = _clip(c.item.artist, 200);
    final full = _candidateKey(
      name,
      singer,
      _clip(c.sourceId, 128),
      _clip(c.strategy.id, 32),
    );
    byFull.putIfAbsent(full, () => []).add(c.item);
    byTitleArtist.putIfAbsent('$name\u001F$singer', () => []).add(c.item);
  }
  final fullCursor = <String, int>{};
  final taCursor = <String, int>{};

  DailyRecommendItem? takeFrom(
    Map<String, List<DailyRecommendItem>> pools,
    Map<String, int> cursors,
    String key,
  ) {
    final list = pools[key];
    if (list == null) return null;
    final i = cursors[key] ?? 0;
    if (i >= list.length) return null;
    cursors[key] = i + 1;
    return list[i];
  }

  final ordered = <DailyRecommendItem>[];
  for (final raw in jsonListOrNull(data['items']) ?? const []) {
    final m = asJsonMapOrNull(raw);
    if (m == null) continue;
    final name = _clip(jsonStringOrNull(m['song_name']) ?? '', 200);
    final singer = _clip(jsonStringOrNull(m['singer']) ?? '', 200);
    final sourceId = _clip(jsonStringOrNull(m['source_id']) ?? '', 128);
    final strategyId = _clip(jsonStringOrNull(m['strategy_id']) ?? '', 32);
    final hit =
        takeFrom(
          byFull,
          fullCursor,
          _candidateKey(name, singer, sourceId, strategyId),
        ) ??
        takeFrom(byTitleArtist, taCursor, '$name\u001F$singer');
    if (hit != null) ordered.add(hit);
  }
  return ordered;
}

// ─── Provider ────────────────────────────────────────────────────

final dailyRecommendProvider =
    AsyncNotifierProvider<DailyRecommendNotifier, DailyRecommendState>(
      DailyRecommendNotifier.new,
    );

/// 每日推荐控制器：候选收集与服务端统一打分、缓存与播放。
class DailyRecommendNotifier extends AsyncNotifier<DailyRecommendState> {
  int _runId = 0;
  bool _disposed = false;

  bool _isRunCurrent(int runId) => !_disposed && runId == _runId;

  bool _isCurrentUser(String ciyuanxiId) =>
      (ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '') == ciyuanxiId;

  Future<({List<DailyRecommendItem> items, DailyRecommendAlgorithm algorithm})>
  _loadFromServer(String ciyuanxiId) async {
    final authNotifier = ref.read(authProvider.notifier);
    final data = await authNotifier.requestAction('get_daily_recommend', {
      'ciyuanxi_id': ciyuanxiId,
    });
    final algorithm = DailyRecommendAlgorithm.fromJson(data);
    final engine = await ref.read(pluginEngineProvider.future);
    final pluginSources = ref.read(pluginManagerProvider).sources;
    final candidates = await _collectCandidates(
      algorithm,
      engine,
      pluginSources,
    );
    final items = await _scoreCandidatesOnServer(
      authNotifier,
      ciyuanxiId,
      algorithm,
      candidates,
    );
    return (items: items, algorithm: algorithm);
  }

  @override
  Future<DailyRecommendState> build() async {
    ref.onDispose(() {
      _disposed = true;
      _runId++;
    });
    _disposed = false;
    final runId = ++_runId;
    final auth = ref.watch(authProvider);
    final ciyuanxiId = auth.user?.ciyuanxiId?.trim() ?? '';
    if (ciyuanxiId.isEmpty) {
      await clearDailyRecommendCache();
      return const DailyRecommendState(loggedIn: false);
    }

    final today = _localDateKey();
    final cached = await _loadCache();
    if (!_isRunCurrent(runId)) {
      return state.valueOrNull ?? const DailyRecommendState();
    }
    if (cached != null &&
        cached.ciyuanxiId == ciyuanxiId &&
        cached.date == today) {
      final items = cached.items;
      unawaited(_backfillWyCovers(items));
      return DailyRecommendState(
        items: items,
        algorithm: cached.algorithm,
        batch: cached.batch,
      );
    }

    final pluginSources = ref.watch(pluginManagerProvider).sources;
    final historical =
        cached != null &&
            cached.ciyuanxiId == ciyuanxiId &&
            cached.items.isNotEmpty
        ? cached
        : null;
    if (historical != null) {
      final items = historical.items;
      unawaited(_backfillWyCovers(items));
      if (pluginSources.any((s) => s.enabled)) {
        unawaited(
          Future<void>.delayed(Duration.zero, () {
            if (!_isRunCurrent(runId)) return Future<void>.value();
            return _refreshFromServer(ciyuanxiId, runId: runId, silent: true);
          }),
        );
      }
      return DailyRecommendState(
        items: items,
        algorithm: historical.algorithm,
        batch: historical.batch,
      );
    }
    if (!pluginSources.any((s) => s.enabled)) {
      return const DailyRecommendState();
    }

    final result = await _loadFromServer(ciyuanxiId);
    if (!_isRunCurrent(runId)) {
      return state.valueOrNull ?? const DailyRecommendState();
    }
    final algorithm = result.algorithm;
    final items = result.items;
    if (items.isNotEmpty) {
      await _saveCache(
        _DailyCache(
          ciyuanxiId: ciyuanxiId,
          date: today,
          batch: 0,
          algorithm: algorithm,
          items: items,
        ),
      );
    }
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

  Future<void> _refreshFromServer(
    String ciyuanxiId, {
    required int runId,
    required bool silent,
  }) async {
    try {
      final cached = await _loadCache();
      final result = await _loadFromServer(ciyuanxiId);
      if (!_isRunCurrent(runId) || !_isCurrentUser(ciyuanxiId)) return;
      final current = state.valueOrNull;
      // 空结果既不覆盖缓存，也不清掉已展示的旧列表。
      if (result.items.isEmpty && (current?.items.isNotEmpty ?? false)) return;
      final nextBatch = (current?.batch ?? cached?.batch ?? 0) + 1;
      if (result.items.isNotEmpty) {
        await _saveCache(
          _DailyCache(
            ciyuanxiId: ciyuanxiId,
            date: _localDateKey(),
            batch: nextBatch,
            algorithm: result.algorithm,
            items: result.items,
          ),
        );
      }
      if (!_isRunCurrent(runId) || !_isCurrentUser(ciyuanxiId)) return;
      unawaited(_backfillWyCovers(result.items));
      state = AsyncData(
        DailyRecommendState(
          items: result.items,
          algorithm: result.algorithm,
          batch: nextBatch,
        ),
      );
    } catch (e, st) {
      if (!_isRunCurrent(runId)) return;
      AppLog.warn('home', '刷新每日推荐失败，保留当前列表: $e');
      final current = state.valueOrNull;
      if (silent || (current != null && current.items.isNotEmpty)) return;
      state = AsyncError(e, st);
    }
  }

  /// 手动刷新始终完整重走服务端流程；静默刷新由旧缓存首屏在后台触发。
  Future<void> refresh({bool silent = false}) async {
    final ciyuanxiId = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
    if (ciyuanxiId.isEmpty) return;
    final runId = ++_runId;
    if (!silent && (state.valueOrNull?.items.isEmpty ?? true)) {
      state = const AsyncLoading();
    }
    await _refreshFromServer(ciyuanxiId, runId: runId, silent: silent);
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
