import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ambient.dart';
import '../../core/haptics.dart';
import '../../core/settings.dart';
import '../../i18n/i18n.dart';
import '../../lyrics/lyric_model.dart';
import '../common/press_scale.dart';
import '../common/rotary_input.dart';
import '../common/watch_fit.dart';
import 'play_page_body.dart' show kPlayerAccent;

/// 逐行高亮歌词视图。
class LyricsView extends ConsumerStatefulWidget {
  const LyricsView({
    super.key,
    required this.lines,
    required this.position,
    required this.isPlaying,
    this.positionListenable,
    this.onSeek,
    this.emptyText = '暂无歌词',
    this.rotaryGuard,
  });

  final List<LyricLine> lines;

  final double position;

  /// 可选位置流：用于隔离外壳高频进度 tick，仅在行号变化时 setState。
  final ValueListenable<double>? positionListenable;

  final bool isPlaying;
  final ValueChanged<double>? onSeek;
  final String emptyText;

  final bool Function()? rotaryGuard;

  @override
  ConsumerState<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends ConsumerState<LyricsView>
    with SingleTickerProviderStateMixin {
  double _rowExtent = 32;

  double _vPad = 0;

  final ScrollController _scroll = ScrollController();
  late final RotaryScroller _rotary;
  TimingNavigator? _navigator;
  List<LyricLine> _lines = const [];
  int _currentIndex = -1;

  int _hapticRow = 0;
  Timer? _hapticDebounce;

  DateTime _manualUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// 当前滚动会话是否由用户拖拽发起（区分拖拽与程序化 animateTo）
  bool _userScrolling = false;

  int _offsetMs = 0;

  bool _showTranslation = true;

  late final Ticker _ticker;
  final ValueNotifier<double> _smoothPos = ValueNotifier(0);
  double _basePos = 0;
  double _baseTime = 0;

  /// 无逐字歌词时不跑平滑动画 Ticker（普通 LRC 无需每帧推进）
  bool _hasKaraoke = false;
  bool _posDirty = true;
  bool _posScheduled = false;

  @override
  void initState() {
    super.initState();
    _basePos = widget.positionListenable?.value ?? widget.position;
    _baseTime = _nowSec();
    _smoothPos.value = _basePos;
    _ticker = createTicker((_) => _pushSmooth());
    _syncLines();
    widget.positionListenable?.addListener(_onExternalPos);
    _updateTicker();
    _schedulePosSync();
    _rotary = RotaryScroller(
      controller: _scroll,
      stepPixelsBuilder: () => _rowExtent * 0.75,
      shouldHandle: () {
        if (!mounted || !_scroll.hasClients) return false;
        if (ModalRoute.of(context)?.isCurrent != true) return false;
        final guard = widget.rotaryGuard;
        return guard == null || guard();
      },
      onSteps: (_) {
        _manualUntil = DateTime.now().add(const Duration(seconds: 4));
        _hapticDebounce?.cancel();
        _hapticDebounce = Timer(const Duration(milliseconds: 150), () {
          if (!mounted || !_scroll.hasClients) return;
          final row = (_scroll.offset / _rowExtent).floor();
          if (row != _hapticRow) {
            _hapticRow = row;
            unawaited(Haptics.tick());
          }
        });
      },
    )..attach();
    ref.listenManual(ambientModeProvider, (_, _) => _updateTicker());
  }

  @override
  void didUpdateWidget(LyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.positionListenable != widget.positionListenable) {
      oldWidget.positionListenable?.removeListener(_onExternalPos);
      widget.positionListenable?.addListener(_onExternalPos);
    }
    if (!identical(oldWidget.lines, widget.lines) &&
        oldWidget.lines != widget.lines) {
      _syncLines();
    }
    if (widget.positionListenable == null &&
        widget.position != oldWidget.position) {
      _posDirty = true;
    }
    if (widget.position != oldWidget.position ||
        widget.isPlaying != oldWidget.isPlaying ||
        widget.rotaryGuard != oldWidget.rotaryGuard) {
      _basePos = widget.positionListenable?.value ?? widget.position;
      _baseTime = _nowSec();
      if (!_ticker.isActive) _smoothPos.value = _basePos;
      _updateTicker();
    }
    if (_posDirty) _schedulePosSync();
  }

  @override
  void dispose() {
    widget.positionListenable?.removeListener(_onExternalPos);
    _rotary.dispose();
    _hapticDebounce?.cancel();
    _ticker.dispose();
    _smoothPos.dispose();
    _scroll.dispose();
    super.dispose();
  }

  static double _nowSec() => DateTime.now().microsecondsSinceEpoch / 1e6;

  double get _estimate =>
      _ticker.isActive ? _basePos + (_nowSec() - _baseTime) : _basePos;

  void _pushSmooth([bool force = false]) {
    final pos = _estimate;
    if (force || (pos - _smoothPos.value).abs() >= 0.012) {
      _smoothPos.value = pos;
    }
  }

  void _updateTicker() {
    final shouldRun =
        widget.isPlaying &&
        _hasKaraoke &&
        !ref.read(ambientModeProvider) &&
        (widget.rotaryGuard?.call() ?? true);
    if (shouldRun && !_ticker.isActive) {
      _basePos = widget.position;
      _baseTime = _nowSec();
      _ticker.start();
      _pushSmooth(true);
    } else if (!shouldRun && _ticker.isActive) {
      final frozen = _basePos + (_nowSec() - _baseTime);
      _ticker.stop();
      _basePos = frozen;
      _baseTime = _nowSec();
      _smoothPos.value = frozen;
    }
  }

  void _syncLines() {
    _lines = _localizedLines(widget.lines);
    _navigator = _lines.isEmpty ? null : TimingNavigator(_lines);
    _hasKaraoke = _lines.any((l) => l.words.isNotEmpty);
    _currentIndex = -1;
    _hapticRow = 0;
    _posDirty = true;
  }

  void _onExternalPos() {
    final pos = widget.positionListenable?.value;
    if (!mounted || pos == null) return;
    _basePos = pos;
    _baseTime = _nowSec();
    if (!_ticker.isActive) _smoothPos.value = pos;
    _applyPosition(pos);
  }

  void _schedulePosSync() {
    if (_posScheduled || !_posDirty) return;
    _posScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _posScheduled = false;
      if (!mounted || !_posDirty) return;
      _posDirty = false;
      _applyPosition();
    });
  }

  /// 歌词原文渲染入口：繁体模式下原文行（含逐字词）统一过一遍简→繁
  /// 转换；译文行（translation/romaji）不动，时间轴数据原样保留。
  List<LyricLine> _localizedLines(List<LyricLine> lines) {
    if (lines.isEmpty) return lines;
    return [
      for (final l in lines)
        l.copyWith(
          text: localizeLyricText(l.text),
          words: [
            for (final w in l.words)
              LyricWord(
                text: localizeLyricText(w.text),
                start: w.start,
                end: w.end,
                romaji: w.romaji,
              ),
          ],
        ),
    ];
  }

  void _applyPosition([double? overrideSec]) {
    if (_navigator == null) return;
    final offsetMs = _offsetMs;
    final posSec =
        overrideSec ?? widget.positionListenable?.value ?? widget.position;
    final idx = _navigator!.findIndex((posSec * 1000).round() - offsetMs);
    if (idx == _currentIndex) return;
    _posDirty = false;
    _currentIndex = idx;
    setState(() {});
    if (idx < 0) return;
    if (DateTime.now().isBefore(_manualUntil)) return;
    _centerOn(idx);
  }

  void _centerOn(int index) {
    if (!_scroll.hasClients) return;
    final viewport = _scroll.position.viewportDimension;
    final target = (_vPad + index * _rowExtent + _rowExtent / 2 - viewport / 2)
        .clamp(0.0, _scroll.position.maxScrollExtent);
    if (ref.read(ambientModeProvider)) {
      _scroll.jumpTo(target);
      return;
    }
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final settings = ref.watch(settingsProvider).valueOrNull;
    final fontMul = const [
      0.85,
      1.0,
      1.15,
      1.3,
    ][(settings?.lyricFontSize ?? 1).clamp(0, 3)];
    _offsetMs = (settings?.lyricOffsetMs ?? 0).clamp(-100, 100);
    _showTranslation = settings?.showLyricsTranslation ?? true;
    _rowExtent = 32 * s * fontMul;
    _vPad = MediaQuery.sizeOf(context).height * 0.3;

    ref.watch(ambientModeProvider);
    // 仅在 position/lines 变化时于 didUpdateWidget 触发一次 post-frame 同步，
    // 普通 build（如滚动/主题刷新）不再每帧注册回调。

    if (_lines.isEmpty) {
      return Center(
        child: Text(
          tr(widget.emptyText),
          style: TextStyle(
            fontSize: 12 * s,
            color: Colors.white.withValues(alpha: 0.4),
          ),
        ),
      );
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        // 仅用户拖拽发起的滚动会话才算手动滚动；程序化 animateTo 完成
        // 也会派发 ScrollEndNotification（dragDetails 为 null），若不区分
        // 会在每次自动居中后误置 4s 锁定，导致后续 1~2 行不跟随居中。
        if (n is ScrollStartNotification) {
          _userScrolling = n.dragDetails != null;
        } else if (n is ScrollUpdateNotification) {
          if (n.dragDetails != null) {
            _userScrolling = true;
            _manualUntil = DateTime.now().add(const Duration(seconds: 4));
          }
        } else if (n is ScrollEndNotification) {
          if (_userScrolling) {
            _userScrolling = false;
            _manualUntil = DateTime.now().add(const Duration(seconds: 4));
          }
        }
        return false;
      },
      child: ShaderMask(
        shaderCallback: (rect) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.0, 0.10, 0.90, 1.0],
          colors: [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent,
          ],
        ).createShader(rect),
        blendMode: BlendMode.dstIn,
        child: ListView.builder(
          controller: _scroll,
          itemExtent: _rowExtent,
          padding: EdgeInsets.symmetric(vertical: _vPad, horizontal: 16 * s),
          itemCount: _lines.length,
          itemBuilder: (context, i) {
            final line = _lines[i];
            final current = i == _currentIndex;
            final baseColor = current
                ? kPlayerAccent
                : Colors.white.withValues(alpha: 0.55);
            final mainFont = (current ? 13.5 : 10.5) * s * fontMul;
            final karaoke = current && line.words.isNotEmpty;
            return PressableScale(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onSeek == null
                    ? null
                    : () => widget.onSeek!(line.timeMs / 1000),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (karaoke)
                      RepaintBoundary(
                        child: ValueListenableBuilder<double>(
                          valueListenable: _smoothPos,
                          builder: (context, pos, _) => FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (final w in line.words)
                                  _karaokeWord(
                                    w,
                                    pos - _offsetMs / 1000.0,
                                    mainFont,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else
                      Text(
                        line.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: mainFont,
                          fontWeight: current
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: baseColor,
                        ),
                      ),
                    if (_showTranslation &&
                        line.translation != null &&
                        line.translation!.isNotEmpty)
                      Text(
                        line.translation!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: (current ? 10 : 8.5) * s * fontMul,
                          color: current
                              ? kPlayerAccent.withValues(alpha: 0.75)
                              : Colors.white.withValues(alpha: 0.32),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _karaokeWord(LyricWord w, double pos, double fontSize) {
    final dur = math.max(0.001, w.end - w.start);
    final progress = ((pos - w.start) / dur).clamp(0.0, 1.0);
    const highlight = Colors.white;
    final dim = Colors.white.withValues(alpha: 0.30);
    final style = TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      height: 1.2,
    );

    if (progress <= 0) {
      return Text(w.text, style: style.copyWith(color: dim));
    }
    if (progress >= 1) {
      return Text(
        w.text,
        style: style.copyWith(
          color: highlight,
          shadows: [
            Shadow(color: Colors.white.withValues(alpha: 0.35), blurRadius: 8),
          ],
        ),
      );
    }

    final featherEnd = (progress + 0.12).clamp(0.0, 1.0);
    final pop = math.sin(progress * math.pi);
    return Transform.translate(
      offset: Offset(0, -1.5 * pop),
      child: Transform.scale(
        scale: 1.0 + 0.04 * pop,
        child: ShaderMask(
          shaderCallback: (bounds) => LinearGradient(
            colors: [highlight, dim],
            stops: [progress, featherEnd],
          ).createShader(bounds),
          child: Text(w.text, style: style.copyWith(color: highlight)),
        ),
      ),
    );
  }
}
