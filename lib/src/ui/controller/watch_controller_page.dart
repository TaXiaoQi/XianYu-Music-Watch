import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../link/link_provider.dart';
import '../../lyrics/lyric_model.dart';
import '../../lyrics/lyrics_repository.dart';
import '../common/root_back_scope.dart';
import '../common/watch_fit.dart';
import '../player/cover_backdrop.dart';
import '../player/lyrics_view.dart';
import '../player/page_dots.dart';
import '../player/play_page_body.dart';
import '../player/player_source.dart';

/// 联动三页播放控制器（入口/播放/歌词）。
class WatchControllerPage extends ConsumerStatefulWidget {
  const WatchControllerPage({
    super.key,
    this.frontBuilder,
    this.isRootHome = false,
  });

  final Widget Function({required bool Function() isCurrent})? frontBuilder;

  final bool isRootHome;

  @override
  ConsumerState<WatchControllerPage> createState() =>
      _WatchControllerPageState();
}

/// 外壳真正关心的非进度状态；1s 插值 position 变化不触发外壳重建。
typedef _LinkShell = ({
  LinkNowPlaying? now,
  bool viaCloud,
  bool isPlaying,
  String? lyricSongId,
  String? lyricPayload,
});

class _WatchControllerPageState extends ConsumerState<WatchControllerPage> {
  bool get _hasFront => widget.frontBuilder != null;
  int get _playIndex => _hasFront ? 1 : 0;
  int get _lyricsIndex => _hasFront ? 2 : 1;

  late final PageController _pageCtrl;
  late int _page;

  /// 位置高频更新专用通道：只通知进度环重绘与歌词行索引核对，
  /// 不再通过整棵外壳 setState 重建首页/封面背景/播放页主体。
  late final ValueNotifier<double> _linkPos;

  /// 解析缓存：key 为歌曲 id，值同时记录来源 payload，歌词负载更新
  ///（如译文补发）时不会命中旧缓存。
  final Map<String, ({String payload, List<LyricLine> lines})> _parsedLyrics =
      {};
  String? _parsingKey;

  @override
  void initState() {
    super.initState();
    _page = _hasFront ? 1 : 0;
    _pageCtrl = PageController(initialPage: _page);
    _linkPos = ValueNotifier(ref.read(linkControllerProvider).position);
    ref.listenManual<double>(linkControllerProvider.select((s) => s.position), (
      _,
      pos,
    ) {
      _linkPos.value = pos;
    });
  }

  @override
  void dispose() {
    _linkPos.dispose();
    _pageCtrl.dispose();
    super.dispose();
  }

  ({String id, String payload, String key})? _lyricData(_LinkShell link) {
    final id = link.lyricSongId;
    final payload = link.lyricPayload;
    if (id == null || payload == null || id != (link.now?.id ?? '')) {
      return null;
    }
    return (
      id: id,
      payload: payload,
      key: '$id|${payload.length}|${payload.hashCode}',
    );
  }

  List<LyricLine> _lyricsOf(_LinkShell link) {
    final data = _lyricData(link);
    if (data == null) return const [];
    final id = data.id;
    final payload = data.payload;
    final key = data.key;
    final cached = _parsedLyrics[id];
    if (cached != null && cached.payload == payload) return cached.lines;
    if (_parsingKey != key) {
      _parsingKey = key;
      unawaited(
        Future(() => parsePayload(payload))
            .then((lines) {
              if (_parsingKey == key) _parsingKey = null;
              if (!mounted) return;
              _parsedLyrics[id] = (payload: payload, lines: lines);
              if (_parsedLyrics.length > 8) {
                _parsedLyrics.remove(_parsedLyrics.keys.first);
              }
              setState(() {});
            })
            .catchError((_) {
              if (_parsingKey == key) _parsingKey = null;
              if (!mounted) return;
              // 解析失败缓存空结果：联动机每次状态刷新（进度 tick）不再重复解析
              _parsedLyrics[id] = (payload: payload, lines: const []);
              if (_parsedLyrics.length > 8) {
                _parsedLyrics.remove(_parsedLyrics.keys.first);
              }
              setState(() {});
            }),
      );
    }
    return const [];
  }

  @override
  Widget build(BuildContext context) {
    final link = ref.watch(
      linkControllerProvider.select(
        (s) => (
          now: s.now,
          viaCloud: s.viaCloud,
          isPlaying: s.isPlaying,
          lyricSongId: s.lyricSongId,
          lyricPayload: s.lyricPayload,
        ),
      ),
    );
    final lyrics = _lyricsOf(link);
    final parsingLyrics =
        lyrics.isEmpty &&
        _parsingKey != null &&
        _parsingKey == _lyricData(link)?.key;
    final now = link.now;
    final coverPath = now != null && now.coverIsFile ? now.cover : null;

    final body = Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: CoverBackdrop(
              cover: CoverRef(
                filePath: coverPath,
                url: now?.coverIsFile == true ? null : now?.cover,
              ),
            ),
          ),
          PageView(
            controller: _pageCtrl,
            onPageChanged: (i) => setState(() => _page = i),
            children: [
              if (_hasFront) widget.frontBuilder!(isCurrent: () => _page == 0),
              PlayPageBody(
                sourceBuilder: () {
                  final cur = ref.read(linkControllerProvider);
                  return LinkPlayerSource(
                    cur,
                    ref.read(linkControllerProvider.notifier),
                  );
                },
                progressListenable: _linkPos,
                showCloudBadge: link.viaCloud,
                emptyText: '手机未在播放',
                rotaryGuard: () => _page == _playIndex,
              ),
              LyricsView(
                lines: lyrics,
                emptyText: parsingLyrics ? '歌词加载中…' : '暂无歌词',
                position: _linkPos.value,
                positionListenable: _linkPos,
                isPlaying: link.isPlaying,
                onSeek: (secs) =>
                    ref.read(linkControllerProvider.notifier).seek(secs),
                rotaryGuard: () => _page == _lyricsIndex,
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 10 * context.watchScale(),
            child: Center(
              child: PageDots(count: (_hasFront ? 3 : 2), current: _page),
            ),
          ),
        ],
      ),
    );

    if (!widget.isRootHome) return body;
    return RootBackScope(pageCtrl: _pageCtrl, child: body);
  }
}
