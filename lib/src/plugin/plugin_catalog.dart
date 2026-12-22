import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../core/json_parse.dart';
import '../i18n/i18n.dart';
import '../player/player_provider.dart';
import '../rust/api.dart';
import 'host_sheet_import.dart';
import 'lx_plugin_gate.dart';
import 'plugin_engine.dart';
import 'plugin_host_fallback.dart';
import 'plugin_models.dart';

part 'plugin_catalog_helpers.dart';
part 'plugin_catalog_import.dart';
part 'plugin_catalog_internal.dart';
part 'plugin_catalog_search.dart';
part 'plugin_catalog_sheet.dart';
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
      (k, v) =>
          now - (jsonNumOrNull(v['ts'])?.toInt() ?? 0) >= _topListCoverTtlMs,
    );
    if (cache.length > 300) {
      final keys = cache.keys.toList()
        ..sort(
          (a, b) => (jsonNumOrNull(cache[a]?['ts'])?.toInt() ?? 0).compareTo(
            jsonNumOrNull(cache[b]?['ts'])?.toInt() ?? 0,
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

/// MusicFree 协议歌单/榜单条目模型。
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

/// MusicFree 协议歌手条目模型。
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

/// MusicFree 协议专辑条目模型。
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

/// 插件目录服务（榜单/歌单/搜索/歌手/专辑/封面）。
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
