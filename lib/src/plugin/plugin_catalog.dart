import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../i18n/i18n.dart';
import '../player/player_provider.dart';
import '../rust/api.dart';
import 'host_sheet_import.dart';
import 'lx_plugin_gate.dart';
import 'plugin_engine.dart';
import 'plugin_host_fallback.dart';
import 'plugin_models.dart';

part 'plugin_catalog_helpers.dart';
part 'plugin_catalog_internal.dart';
part 'plugin_catalog_search.dart';
part 'plugin_catalog_toplist.dart';

// 榜单封面回填缓存：部分 MF 插件的榜单 API 不返回封面（如 bilibili 每周必看/
// 排行榜只有标题），插件只能给所有条目塞同一张静态图标；App 侧按「榜单第一页
// 首个视频封面」回填，结果持久化 7 天（每周必看期号每周轮换，缓存键含期号自然失效）
const String _kTopListCoverCacheKey = 'plugin.toplist_covers.v1';
const int _topListCoverTtlMs = 7 * 24 * 60 * 60 * 1000;
const int _topListCoverFetchCap = 12;
Map<String, Map<String, dynamic>>? _topListCoverCache;
final Map<String, Future<String?>> _topListCoverInflight = {};

Future<Map<String, Map<String, dynamic>>> _loadTopListCoverCache() async {
  final cached = _topListCoverCache;
  if (cached != null) return cached;
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kTopListCoverCacheKey);
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _topListCoverCache = decoded.map<String, Map<String, dynamic>>(
          (k, v) => MapEntry(
            k.toString(),
            v is Map ? Map<String, dynamic>.from(v) : {},
          ),
        );
      }
    }
  } catch (e) {
    AppLog.debug('plugin', '读取榜单封面缓存失败: $e');
  }
  return _topListCoverCache ??= {};
}

Future<void> _saveTopListCoverCache(
  Map<String, Map<String, dynamic>> cache,
) async {
  _topListCoverCache = cache;
  try {
    final now = DateTime.now().millisecondsSinceEpoch;
    cache.removeWhere(
      (k, v) => now - ((v['ts'] as num?)?.toInt() ?? 0) >= _topListCoverTtlMs,
    );
    if (cache.length > 300) {
      final keys = cache.keys.toList()
        ..sort(
          (a, b) => ((cache[a]!['ts'] as num?)?.toInt() ?? 0).compareTo(
            (cache[b]!['ts'] as num?)?.toInt() ?? 0,
          ),
        );
      for (final k in keys.take(cache.length - 300)) {
        cache.remove(k);
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTopListCoverCacheKey, jsonEncode(cache));
  } catch (e) {
    AppLog.debug('plugin', '保存榜单封面缓存失败: $e');
  }
}

class MfSheetItem {
  final String id;
  final String title;
  final String artist;
  final String? coverUrl;
  final int? playCount;
  final int? trackCount;
  final String platform;
  final String pluginId;
  final bool isTopList;
  final bool isAlbum;
  final Map<String, dynamic> raw;

  const MfSheetItem({
    required this.id,
    required this.title,
    this.artist = '',
    this.coverUrl,
    this.playCount,
    this.trackCount,
    this.platform = '',
    required this.pluginId,
    this.isTopList = false,
    this.isAlbum = false,
    required this.raw,
  });

  String get subtitle {
    final tc = trackCount;
    final pc = playCount;
    final parts = <String>[
      if (artist.isNotEmpty) artist,
      if (tc != null && tc > 0) tr('{n} 首', {'n': tc}),
      if (pc != null && pc > 0) _formatCount(pc),
    ];
    return parts.join(' · ');
  }

  static String _formatCount(int n) {
    if (n >= 100000000) {
      return tr('{n}亿', {'n': (n / 100000000).toStringAsFixed(1)});
    }
    if (n >= 10000) return tr('{n}万', {'n': (n / 10000).toStringAsFixed(1)});
    return '$n';
  }
}

class MfArtistItem {
  final String id;
  final String name;
  final String? avatarUrl;
  final String platform;
  final String pluginId;
  final Map<String, dynamic> raw;

  const MfArtistItem({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.platform = '',
    required this.pluginId,
    required this.raw,
  });
}

class MfAlbumItem {
  final String id;
  final String name;
  final String artist;
  final String? coverUrl;
  final String platform;
  final String pluginId;
  final Map<String, dynamic> raw;

  const MfAlbumItem({
    required this.id,
    required this.name,
    this.artist = '',
    this.coverUrl,
    this.platform = '',
    required this.pluginId,
    required this.raw,
  });
}

class PluginCatalogService {
  final PluginEngine engine;
  final List<PluginSource> sources;

  PluginCatalogService(this.engine, this.sources);

  List<PluginSource> get musicFreeSources =>
      sources.where((s) => s.enabled && s.format.usesMfSandbox).toList();

  /// 已启用且覆盖榜单平台（wy/kg/kw/tx）的 LX 音源，
  /// 榜单能力由 lx_toplist 兜底模块保证，无需探测插件方法
  List<PluginSource> get lxToplistSources => sources
      .where(
        (s) =>
            s.enabled &&
            s.format == PluginFormat.lx &&
            s.sources.toSet().intersection(const {
              'wy',
              'kg',
              'kw',
              'tx',
            }).isNotEmpty,
      )
      .toList();

  // ==================== 宿主歌单全量兜底（插件单页截断） ====================

  // 部分聚合插件歌单详情不分页，且上游接口单页有上限（酷狗 31 / QQ 50），
  // 而宿主 playlist_fetcher（导入链路）能拿全量。此处仅在插件首页之后做
  // 截断检测，命中时用宿主实现补全（kg/wy/tx/kw/mg 有宿主实现的平台）。
  int? _sheetDeclaredCount(Map<String, dynamic> sheetItem) {
    const keys = [
      'trackCount',
      'trackcount',
      'track_count',
      'worksNum',
      'worksnum',
      'totalworks',
      'songcount',
      'songCount',
      'song_count',
      'totalSongNum',
      'total_song_num',
    ];
    final raw = sheetItem['rawData'];
    for (final entry in [
      sheetItem,
      if (raw is Map) Map<String, dynamic>.from(raw),
    ]) {
      for (final k in keys) {
        final v = entry[k];
        final n = v is num
            ? v.toInt()
            : (v is String && RegExp(r'^\d+$').hasMatch(v)
                  ? int.tryParse(v)
                  : null);
        if (n != null && n > 0) return n;
      }
    }
    return null;
  }

  // ID 比对键并集（小写）：插件条目与宿主条目的标识字段形态不同，取双方常见字段
  List<String> _sheetSongIdKeys(dynamic item) {
    if (item is! Map) return const [];
    final raw = item['rawData'];
    return [
          item['id'],
          item['songmid'],
          item['songId'],
          item['song_id'],
          item['hash'],
          item['audioId'],
          item['audio_id'],
          item['musicId'],
          if (raw is Map) ...[
            raw['songmid'],
            raw['songId'],
            raw['hash'],
            raw['id'],
          ],
        ]
        .where((v) => v != null && v.toString().isNotEmpty)
        .map((v) => v.toString().toLowerCase())
        .toList();
  }

  // 截断检测与宿主补全（仅 page===1 调用）：
  // 1) 声明曲目数已知且 ≤ 插件首页 → 首页已完整；
  // 2) 插件未声称结尾（isEnd !== true）→ 交回常规分页循环；
  // 3) 插件声称结尾 → 探测第二页确认单页型后，依次试宿主全量；结果必须
  //    严格多于插件首页，且至少 1 首能与首页对上 ID（防纯数字 ID 跨平台撞车串单）。
  Future<List<PluginSearchResult>?> _hostFullSheetIfTruncated(
    PluginSource source,
    Map<String, dynamic> sheetItem,
    List<Map<String, dynamic>> page1List,
    bool? page1IsEnd,
  ) async {
    final declared = _sheetDeclaredCount(sheetItem);
    if (declared != null && declared <= page1List.length) return null;
    if (page1IsEnd != true) return null;

    var probeCount = 0;
    var probeFirstKeys = const <String>[];
    try {
      final probeRaw = await _tryCallRaw(source, 'getMusicSheetInfo', [
        sheetItem,
        2,
      ]);
      if (probeRaw != null) {
        final probeList = extractMfResultList(probeRaw);
        probeCount = probeList.length;
        probeFirstKeys = probeList.isNotEmpty
            ? _sheetSongIdKeys(probeList.first)
            : const [];
      }
    } catch (_) {
      // 第二页异常按「不翻页」处理
    }
    if (probeCount > 0) {
      // 单页型插件可能忽略 page 参数，第二页返回与首页相同的内容。
      // 首条 ID 对得上 → 视为未翻页，继续走宿主全量兜底；否则交回常规分页循环。
      final page1FirstKeys = _sheetSongIdKeys(page1List.first);
      final duplicated = probeFirstKeys.any(page1FirstKeys.contains);
      if (!duplicated) return null;
    }

    final rawId = sheetItem['rawData'] is Map
        ? (sheetItem['rawData'] as Map)['id']
        : null;
    final sheetId = (sheetItem['id'] ?? rawId ?? '').toString().trim();
    if (sheetId.isEmpty) return null;
    final page1Keys = <String>{
      for (final s in page1List) ..._sheetSongIdKeys(s),
    };

    final runners = <String, Future<HostSheetImportResult?> Function(String)>{
      'kg': KgSheetImport.import,
      'wy': WySheetImport.import,
      'tx': TxSheetImport.import,
      'kw': KwSheetImport.import,
      'mg': MgSheetImport.import,
    };
    for (final entry in runners.entries) {
      try {
        final result = await entry.value(sheetId);
        if (result == null ||
            result.tracks.isEmpty ||
            result.tracks.length <= page1List.length) {
          continue;
        }
        final overlapped = result.tracks.any(
          (s) => _sheetSongIdKeys(s).any(page1Keys.contains),
        );
        if (!overlapped) continue;
        AppLog.debug(
          'plugin',
          '[${source.name}] 歌单详情单页截断(${page1List.length}/${result.tracks.length})，'
              '宿主 ${entry.key} 全量兜底: $sheetId',
        );
        // 复用 _importedTracks 条目形状：播放链路与导入歌单一致
        return result.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
      } catch (e) {
        AppLog.warn('plugin', '[${source.name}] 宿主 ${entry.key} 歌单详情兜底失败: $e');
      }
    }
    return null;
  }

  List<Map<String, dynamic>>? _importedTracksOf(Map<String, dynamic> item) {
    final raw = item['_importedTracks'];
    if (raw is List && raw.isNotEmpty) {
      return raw
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    return null;
  }

  Future<bool> supportsSheetImport(PluginSource source) => _availableMethods(
    source,
  ).then((m) => m.contains('importMusicSheet') || m.contains('importPlaylist'));

  Future<List<Map<String, dynamic>>> _importSheetRaw(
    PluginSource source,
    String urlLike,
  ) async {
    final methods = await _availableMethods(source);
    if (!methods.contains('importMusicSheet')) return const [];
    return _tryCallRawList(source, 'importMusicSheet', [urlLike]);
  }

  Future<List<PluginSearchResult>> importMusicSheet(
    PluginSource source,
    String urlLike,
  ) async {
    final raw = await _importSheetRaw(source, urlLike);
    if (raw.isEmpty) return const [];
    final songs = raw
        .map((e) => mfItemToSearchResult(e, source))
        .where((r) => r.name.isNotEmpty)
        .take(2000)
        .toList();
    return _maybeFillQqDurations(source, songs);
  }

  Future<PluginSearchResult?> importMusicItem(
    PluginSource source,
    String urlLike,
  ) async {
    final methods = await _availableMethods(source);
    if (!methods.contains('importMusicItem')) return null;
    final raw = await _tryCallRaw(source, 'importMusicItem', [urlLike]);
    if (raw == null) return null;
    Map<String, dynamic>? item;
    if (raw is Map && (raw['id'] != null || raw['songmid'] != null)) {
      item = raw.cast<String, dynamic>();
    } else {
      final list = extractMfResultList(raw);
      if (list.isNotEmpty) item = list.first;
    }
    if (item == null) return null;
    final r = mfItemToSearchResult(item, source);
    return r.name.isEmpty ? null : r;
  }

  /// 判断输入是否像歌单分享链接或纯数字歌单 ID。
  /// 自己的歌单只能靠链接/ID 精确导入，公开搜索搜不到。
  static bool looksLikeSheetLinkOrId(String keyword) {
    final t = keyword.trim().toLowerCase();
    if (t.isEmpty) return false;
    if (RegExp(r'^\d{6,}$').hasMatch(t)) return true;
    return RegExp(
      r'https?://|\.com|\.cn|\.cc|netease|kugou|kuwo|qishui|douyin|qq\.com',
    ).hasMatch(t);
  }

  /// 链接/歌单 ID 精确导入：am importPlaylist → 插件 importMusicSheet →
  /// 五平台宿主兜底。返回 null 表示该音源无法精确导入此输入。
  /// 供 searchSheets 使用（不落公开搜索）。
  Future<MfSheetItem?> importSheetExact(
    PluginSource source,
    String keyword,
  ) async {
    // am 插件（animemusic/1）歌单导入：importPlaylist 返回真实歌单
    // 名/封面/创建者，优先走它
    final methods = await _availableMethods(source);
    if (methods.contains('importPlaylist')) {
      final raw = await _tryCallRaw(source, 'importPlaylist', [keyword]);
      final sheet = _sheetFromAnimeImport(source, keyword, raw);
      if (sheet != null) return sheet;
    }
    final direct = await _tryCallRawList(source, 'importMusicSheet', [keyword]);
    if (direct.isNotEmpty) {
      return _sheetFromImportedTracks(source, keyword, direct).first;
    }
    // 插件对部分平台歌单解析失败或返回空：宿主兜底
    final kgSheet = await _kgFallbackSheet(source, keyword);
    if (kgSheet != null) return kgSheet;
    final qsSheet = await _qsFallbackSheet(source, keyword);
    if (qsSheet != null) return qsSheet;
    final wySheet = await _wyFallbackSheet(source, keyword);
    if (wySheet != null) return wySheet;
    final txSheet = await _txFallbackSheet(source, keyword);
    if (txSheet != null) return txSheet;
    final kwSheet = await _kwFallbackSheet(source, keyword);
    if (kwSheet != null) return kwSheet;
    final mgSheet = await _mgFallbackSheet(source, keyword);
    if (mgSheet != null) return mgSheet;
    return null;
  }

  Future<List<MfSheetItem>> searchSheets(
    PluginSource source,
    String keyword,
  ) async {
    // 链接/歌单 ID 优先走 importMusicSheet 精确导入：公开搜索会把链接当
    // 关键词，搜出来的全是别人的同名歌单。
    final linkLike = looksLikeSheetLinkOrId(keyword);
    if (linkLike) {
      final exact = await importSheetExact(source, keyword);
      if (exact != null) return [exact];
    }
    for (final type in ['sheet', 'playlist', 'album']) {
      final list = await _tryCallRawList(source, 'search', [keyword, 1, type]);
      if (list.isEmpty) continue;
      final sheets = list
          .map((m) {
            if (type == 'album') m['_isAlbum'] = true;
            return _toSheet(m, source);
          })
          .where((s) => s.title.isNotEmpty)
          .toList();
      if (sheets.isNotEmpty) return sheets;
    }
    if (!linkLike) {
      final rawTracks = await _tryCallRawList(source, 'importMusicSheet', [
        keyword,
      ]);
      if (rawTracks.isNotEmpty) {
        return _sheetFromImportedTracks(source, keyword, rawTracks);
      }
    }
    return const [];
  }

  List<MfSheetItem> _sheetFromImportedTracks(
    PluginSource source,
    String keyword,
    List<Map<String, dynamic>> tracks,
  ) {
    final title = tr('{name}收藏夹', {'name': source.name});
    return [
      MfSheetItem(
        id: keyword,
        title: title,
        coverUrl: _extractCover(tracks.first),
        trackCount: tracks.length,
        platform: source.name,
        pluginId: source.id,
        raw: {'id': keyword, 'title': title, '_importedTracks': tracks},
      ),
    ];
  }

  /// 酷狗歌单宿主兜底：插件 importMusicSheet 失败后调用。
  /// 链接类输入直接尝试；纯数字 ID 仅在酷狗系插件下尝试。
  Future<MfSheetItem?> _kgFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        KgSheetImport.isKgKeyword(keyword) ||
        (looksLikeSheetLinkOrId(keyword) &&
            KgSheetImport.isKgSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'kg')) return null;
    final kg = await KgSheetImport.import(keyword);
    if (kg == null || kg.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, kg);
  }

  /// 汽水歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _qsFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        QishuiSheetImport.isQishuiKeyword(keyword) ||
        (looksLikeSheetLinkOrId(keyword) &&
            QishuiSheetImport.isQishuiSource(source.name, source.sources));
    // 内置兜底仅在存在启用的汽水相关插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'qishui')) return null;
    final qs = await QishuiSheetImport.import(keyword);
    if (qs == null || qs.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, qs);
  }

  /// 网易云歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _wyFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        WySheetImport.isWyKeyword(keyword) ||
        (looksLikeSheetLinkOrId(keyword) &&
            WySheetImport.isWySource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'wy')) return null;
    final wy = await WySheetImport.import(keyword);
    if (wy == null || wy.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, wy);
  }

  /// QQ 音乐歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _txFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        TxSheetImport.isTxKeyword(keyword) ||
        (looksLikeSheetLinkOrId(keyword) &&
            TxSheetImport.isTxSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'tx')) return null;
    final tx = await TxSheetImport.import(keyword);
    if (tx == null || tx.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, tx);
  }

  /// 酷我歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _kwFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        KwSheetImport.isKwKeyword(keyword) ||
        (looksLikeSheetLinkOrId(keyword) &&
            KwSheetImport.isKwSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'kw')) return null;
    final kw = await KwSheetImport.import(keyword);
    if (kw == null || kw.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, kw);
  }

  /// 咪咕歌单宿主兜底：插件 importMusicSheet 返回空后调用。
  Future<MfSheetItem?> _mgFallbackSheet(
    PluginSource source,
    String keyword,
  ) async {
    final applicable =
        MgSheetImport.isMgKeyword(keyword) ||
        (looksLikeSheetLinkOrId(keyword) &&
            MgSheetImport.isMgSource(source.name, source.sources));
    // 内置 lx 兜底仅在对应平台有启用插件时可用
    if (!applicable || !hasEnabledLxPluginFor(sources, 'mg')) return null;
    final mg = await MgSheetImport.import(keyword);
    if (mg == null || mg.tracks.isEmpty) return null;
    return _hostImportSheetItem(source, keyword, mg);
  }

  Future<MfSheetItem> _hostImportSheetItem(
    PluginSource source,
    String keyword,
    HostSheetImportResult result,
  ) async {
    final songs = result.tracks
        .map((e) => mfItemToSearchResult(e, source))
        .where((r) => r.name.isNotEmpty)
        .toList();
    final title = result.name.isNotEmpty
        ? result.name
        : tr('{name}收藏夹', {'name': source.name});
    return MfSheetItem(
      id: keyword,
      title: title,
      artist: result.author,
      coverUrl: result.cover.isNotEmpty
          ? result.cover
          : (result.tracks.isNotEmpty
                ? _extractCover(result.tracks.first)
                : null),
      trackCount: songs.isNotEmpty ? songs.length : result.tracks.length,
      platform: source.name,
      pluginId: source.id,
      raw: {'id': keyword, 'title': title, '_importedTracks': result.tracks},
    );
  }

  /// 宿主侧歌单兜底导入（歌单源更新链路用）：
  /// 酷狗→汽水→网易云→QQ→酷我→咪咕依次尝试（新四平台按来源门槛收敛数字 ID 歧义）。
  /// 返回原始曲目 map。
  Future<List<Map<String, dynamic>>> importHostSheetRaw(
    PluginSource source,
    String urlLike,
  ) async {
    // 内置 lx 兜底仅在对应平台有启用插件时可用（无插件不兜底）
    final kg = hasEnabledLxPluginFor(sources, 'kg')
        ? await KgSheetImport.import(urlLike)
        : null;
    if (kg != null && kg.tracks.isNotEmpty) {
      final songs = kg.tracks
          .map((e) => mfItemToSearchResult(e, source))
          .where((r) => r.name.isNotEmpty)
          .toList();
      if (songs.isNotEmpty) return kg.tracks;
    }
    final qs = hasEnabledLxPluginFor(sources, 'qishui')
        ? await QishuiSheetImport.import(urlLike)
        : null;
    if (qs != null && qs.tracks.isNotEmpty) {
      final songs = qs.tracks
          .map((e) => mfItemToSearchResult(e, source))
          .where((r) => r.name.isNotEmpty)
          .toList();
      if (songs.isNotEmpty) return qs.tracks;
    }
    if ((WySheetImport.isWyKeyword(urlLike) ||
            WySheetImport.isWySource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'wy')) {
      final wy = await WySheetImport.import(urlLike);
      if (wy != null && wy.tracks.isNotEmpty) {
        final songs = wy.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return wy.tracks;
      }
    }
    if ((TxSheetImport.isTxKeyword(urlLike) ||
            TxSheetImport.isTxSource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'tx')) {
      final tx = await TxSheetImport.import(urlLike);
      if (tx != null && tx.tracks.isNotEmpty) {
        final songs = tx.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return tx.tracks;
      }
    }
    if ((KwSheetImport.isKwKeyword(urlLike) ||
            KwSheetImport.isKwSource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'kw')) {
      final kw = await KwSheetImport.import(urlLike);
      if (kw != null && kw.tracks.isNotEmpty) {
        final songs = kw.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return kw.tracks;
      }
    }
    if ((MgSheetImport.isMgKeyword(urlLike) ||
            MgSheetImport.isMgSource(source.name, source.sources)) &&
        hasEnabledLxPluginFor(sources, 'mg')) {
      final mg = await MgSheetImport.import(urlLike);
      if (mg != null && mg.tracks.isNotEmpty) {
        final songs = mg.tracks
            .map((e) => mfItemToSearchResult(e, source))
            .where((r) => r.name.isNotEmpty)
            .toList();
        if (songs.isNotEmpty) return mg.tracks;
      }
    }
    return const [];
  }

  /// am importPlaylist 返回 {id,title,cover,creator,desc,total,list}，
  /// 曲目结构同 search；用真实歌单元数据包成单一导入结果
  MfSheetItem? _sheetFromAnimeImport(
    PluginSource source,
    String keyword,
    dynamic raw,
  ) {
    if (raw is! Map) return null;
    final list = raw['list'];
    if (list is! List || list.isEmpty) return null;
    final tracks = list
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    final title = (raw['title'] ?? '').toString().trim();
    final total = _toInt(raw['total']) ?? 0;
    return MfSheetItem(
      id: keyword,
      title: title.isNotEmpty ? title : tr('{name}歌单', {'name': source.name}),
      artist: (raw['creator'] ?? '').toString(),
      coverUrl: (raw['cover'] ?? '').toString(),
      trackCount: total > 0 ? total : tracks.length,
      platform: source.name,
      pluginId: source.id,
      raw: {'id': keyword, 'title': title, '_importedTracks': tracks},
    );
  }

  // ==================== 队列项转换 ====================

  static QueueItem toQueueItem(PluginSource source, PluginSearchResult r) {
    final songJson = jsonEncode({
      'pluginId': source.id,
      'format': source.format.value,
      'musicInfo': r.toJson(),
    });
    return QueueItem(
      path: 'plugin://${source.id}/${r.songmid}',
      title: r.name,
      artist: r.singer,
      album: r.albumName,
      durationMs: parseIntervalMs(r.interval),
      coverUrl: r.img,
      onlineSongJson: songJson,
      onlineQuality: '320k',
    );
  }
}
