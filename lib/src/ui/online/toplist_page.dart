import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_exception.dart';
import '../../core/application_logger.dart';
import '../../core/watch_fit.dart';
import '../../i18n/i18n.dart';
import '../../player/player_provider.dart';
import '../../plugin/plugin_catalog.dart';
import '../../plugin/plugin_models.dart';
import '../../plugin/plugin_provider.dart';
import '../../plugin/plugin_search.dart';
import '../common/press_scale.dart';
import '../common/stepped_list.dart';
import '../common/theme_colors.dart';
import '../local/local_music_hub.dart';

/// 音源榜单列表页。
class TopListPage extends ConsumerStatefulWidget {
  const TopListPage({super.key});

  @override
  ConsumerState<TopListPage> createState() => _TopListPageState();
}

class _TopListPageState extends ConsumerState<TopListPage> {
  bool _loading = true;
  String? _error;
  List<(PluginSource, MfSheetItem)> _entries = [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final engine = await ref.read(pluginEngineProvider.future);
      final sources = await engine.store.loadSources();
      final enabled = sources.where((s) => s.enabled).toList();
      if (enabled.isEmpty) {
        throw AppException(tr('尚未安装插件，去插件管理添加'), code: 'no_plugin');
      }
      final catalog = PluginCatalogService(engine, enabled);

      final merged = <(PluginSource, MfSheetItem)>[];
      await Future.wait([
        for (final s in enabled)
          () async {
            try {
              if (!await catalog.supportsTopLists(s)) return;
              final lists = await catalog.getTopLists(s);
              for (final it in lists) {
                merged.add((s, it));
              }
            } catch (e) {
              AppLog.warn('plugin', '[toplist] ${s.name} 榜单获取失败: $e');
            }
          }(),
      ]);
      if (!mounted) return;
      setState(() {
        _entries = merged;
        _loading = false;
        if (merged.isEmpty) _error = tr('当前插件均不支持榜单');
      });
      // 插件榜单常为静态图标占位（API 无封面），先展示再后台回填真实封面
      unawaited(_enrichCovers(catalog));
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = localizeError(e);
        });
      }
    }
  }

  Future<void> _enrichCovers(PluginCatalogService catalog) async {
    final bySource = <PluginSource, List<MfSheetItem>>{};
    for (final (s, b) in _entries) {
      (bySource[s] ??= []).add(b);
    }
    for (final entry in bySource.entries) {
      try {
        final enriched = await catalog.enrichTopListCovers(
          entry.key,
          entry.value,
        );
        if (!mounted) return;
        // 该源无需回填（原样返回）时跳过本组，继续后续音源
        if (identical(enriched, entry.value)) continue;
        final byId = {for (final b in enriched) b.id: b};
        setState(() {
          _entries = _entries
              .map(
                (e) => identical(e.$1, entry.key) && byId.containsKey(e.$2.id)
                    ? (e.$1, byId[e.$2.id]!)
                    : e,
              )
              .toList();
        });
      } catch (e) {
        AppLog.debug('plugin', '榜单封面补全失败: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final headerRow = PageTitleHeader(
      tr('音源榜单'),
      showBack: true,
      trailing: PressableScale(
        pressScale: 0.88,
        child: IconButton(
          tooltip: tr('刷新'),
          onPressed: _loading ? null : _load,
          icon: Icon(Icons.refresh_rounded, size: 20 * s),
        ),
      ),
    );
    final body = _loading
        ? Column(
            children: [
              headerRow,
              Expanded(
                child: Center(
                  child: SizedBox(
                    width: 26 * s,
                    height: 26 * s,
                    child: CircularProgressIndicator(strokeWidth: 2.4 * s),
                  ),
                ),
              ),
            ],
          )
        : _error != null
        ? Column(
            children: [
              headerRow,
              Expanded(
                child: Center(
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12 * s,
                      height: 1.7,
                      color: Colors.white.withValues(alpha: 0.5),
                    ),
                  ),
                ),
              ),
            ],
          )
        : SteppedListView(
            header: headerRow,
            itemCount: _entries.length,
            itemBuilder: (context, i) {
              final (src, it) = _entries[i];
              return SteppedTile(
                leading: ClipOval(child: _SheetCover(url: it.coverUrl)),
                title: it.title,
                subtitle: src.name,
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  size: 22 * s,
                  color: Colors.white.withValues(alpha: 0.35),
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => TopListDetailPage(source: src, item: it),
                  ),
                ),
              );
            },
          );
    return Scaffold(body: SafeArea(child: body));
  }
}

/// 音源榜单详情页。
class TopListDetailPage extends ConsumerStatefulWidget {
  const TopListDetailPage({
    super.key,
    required this.source,
    required this.item,
  });

  final PluginSource source;
  final MfSheetItem item;

  @override
  ConsumerState<TopListDetailPage> createState() => _TopListDetailPageState();
}

class _TopListDetailPageState extends ConsumerState<TopListDetailPage> {
  bool _loading = true;
  bool _starting = false;
  String? _error;
  List<PluginSearchResult> _songs = [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final engine = await ref.read(pluginEngineProvider.future);
      final catalog = PluginCatalogService(engine, [widget.source]);
      // 榜单分页拉全（与桌面端同策略）：整页 30 条继续翻页，
      // 不足整页/零新增（插件不分页时返回重复数据）即到底
      final songs = <PluginSearchResult>[];
      final seen = <String>{};
      const maxPages = 10;
      for (var page = 1; page <= maxPages; page++) {
        final list = await catalog.getTopListDetail(
          widget.source,
          widget.item.raw,
          page: page,
        );
        if (!mounted) return;
        var added = 0;
        for (final s in list) {
          if (seen.add('${s.source}:${s.songmid}')) {
            songs.add(s);
            added++;
          }
        }
        if (list.isEmpty || added == 0 || list.length < 30) break;
      }
      if (!mounted) return;
      setState(() {
        _songs = songs;
        _loading = false;
        if (songs.isEmpty) _error = tr('榜单为空');
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = tr('加载失败：{e}', {'e': localizeError(e)});
        });
      }
    }
  }

  Future<void> _play(int index) async {
    if (_starting || index < 0 || index >= _songs.length) return;
    _starting = true;
    try {
      final engine = await ref.read(pluginEngineProvider.future);
      final service = PluginSearchService(engine, [widget.source]);
      final items = _songs
          .map((r) => service.toQueueItem(widget.source, r))
          .toList();
      await ref
          .read(playerProvider.notifier)
          .playQueue(items, startIndex: index);
      if (!mounted) return;
      openHubPlayer(context);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('播放失败：{e}', {'e': localizeError(e)})),
          duration: const Duration(seconds: 2),
        ),
      );
    } finally {
      _starting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cover = widget.item.coverUrl;
    final s = context.watchScale();
    final headerRow = Padding(
      padding: EdgeInsets.symmetric(horizontal: 4 * s),
      child: Row(
        children: [
          const BackButton(),
          SizedBox(width: 8 * s),
          SizedBox(
            width: 34 * s,
            height: 34 * s,
            child: ClipOval(child: _SheetCover(url: cover)),
          ),
          SizedBox(width: 8 * s),
          Expanded(
            child: Text(
              widget.item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14 * s, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    final body = _loading
        ? Column(
            children: [
              headerRow,
              Expanded(
                child: Center(
                  child: SizedBox(
                    width: 26 * s,
                    height: 26 * s,
                    child: CircularProgressIndicator(strokeWidth: 2.4 * s),
                  ),
                ),
              ),
            ],
          )
        : _error != null
        ? Column(
            children: [
              headerRow,
              Expanded(
                child: Center(
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12 * s,
                      color: Colors.white.withValues(alpha: 0.5),
                    ),
                  ),
                ),
              ),
            ],
          )
        : SteppedListView(
            header: headerRow,
            itemCount: _songs.length,
            itemBuilder: (context, i) {
              final r = _songs[i];
              return SteppedTile(
                leading: SizedBox(
                  width: 24 * s,
                  child: Text(
                    '${i + 1}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15 * s,
                      fontWeight: FontWeight.w700,
                      color: i < 3
                          ? kDanger
                          : Colors.white.withValues(alpha: 0.4),
                    ),
                  ),
                ),
                title: r.name,
                subtitle: r.singer,
                onTap: () => _play(i),
              );
            },
          );
    return Scaffold(body: SafeArea(child: body));
  }
}

class _SheetCover extends StatelessWidget {
  const _SheetCover({this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final u = url;
    final w = (u != null && u.isNotEmpty)
        ? (u.startsWith('http')
              ? Image.network(
                  u,
                  fit: BoxFit.cover,
                  cacheWidth: 96,
                  errorBuilder: (_, _, _) => const _SheetIcon(),
                )
              : Image.file(
                  File(u),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const _SheetIcon(),
                ))
        : const _SheetIcon();
    return SizedBox(width: 44 * s, height: 44 * s, child: w);
  }
}

class _SheetIcon extends StatelessWidget {
  const _SheetIcon();

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return ColoredBox(
      color: Colors.white.withValues(alpha: 0.08),
      child: Icon(
        Icons.leaderboard_rounded,
        size: 18 * s,
        color: Colors.white.withValues(alpha: 0.5),
      ),
    );
  }
}
