import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:wearable_rotary/wearable_rotary.dart';

import '../../core/haptics.dart';
import '../../core/watch_fit.dart';
import '../../i18n/i18n.dart';
import '../../player/online_quality_probe.dart';
import '../common/full_dialog.dart';
import '../common/play_pause_icon.dart';
import '../common/press_scale.dart';
import '../common/rotary_input.dart';
import '../common/stepped_list.dart';
import 'effects_page.dart';
import 'player_source.dart';
import 'quality_label.dart';
import '../common/theme_colors.dart';

const Color kPlayerAccent = kAccent;

class PlayPageBody extends StatefulWidget {
  const PlayPageBody({
    super.key,
    required this.sourceBuilder,
    this.showCloudBadge = false,
    this.emptyText = '未在播放',
    this.emptyActionLabel,
    this.onEmptyAction,
    this.rotaryGuard,
  });

  final PlayerViewSource Function() sourceBuilder;

  final bool showCloudBadge;

  final String emptyText;

  final String? emptyActionLabel;
  final VoidCallback? onEmptyAction;

  final bool Function()? rotaryGuard;

  @override
  State<PlayPageBody> createState() => _PlayPageBodyState();
}

class _PlayPageBodyState extends State<PlayPageBody> {
  StreamSubscription<RotaryEvent>? _rotarySub;
  final RotaryQuantizer _rotary = RotaryQuantizer();

  double? _volume;

  DateTime _lastRotary = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _volumeSendTimer;

  bool _volumePageOpen = false;

  double? _scrubTarget;

  /// 圆环拖拽防抖：pan 起点与激活标记，位移过阈值才进入进度调节
  Offset? _panOrigin;
  bool _scrubActive = false;
  static const double _ringScrubSlop = 8;

  /// 按下视觉反馈（放大动画），与 [_scrubActive] 分档
  bool _ringPressed = false;

  bool _longSeeking = false;
  bool _longSeekForward = true;
  Timer? _seekSendTimer;
  Timer? _longSeekTimer;

  /// 已提示过的播放错误（同一错误只弹一次；错误清空后重置）
  String? _lastShownError;

  @override
  void initState() {
    super.initState();
    _rotarySub = rotaryEvents.listen(_onRotary);
  }

  @override
  void dispose() {
    _rotarySub?.cancel();
    _volumeSendTimer?.cancel();
    _seekSendTimer?.cancel();
    _longSeekTimer?.cancel();
    super.dispose();
  }

  void _onRotary(RotaryEvent event) {
    if (!mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final guard = widget.rotaryGuard;
    if (guard != null && !guard()) return;
    final steps = _rotary.add(event);
    if (steps == 0 || _volumePageOpen) return;
    _volumePageOpen = true;
    Haptics.tick();
    final src = widget.sourceBuilder();
    _lastRotary = DateTime.now();
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => PlayerVolumePage(
              initial: _effectiveVolume(src),
              onChanged: _onVolumePageChanged,
            ),
          ),
        )
        .whenComplete(() => _volumePageOpen = false);
  }

  /// 当前显示/调节起点的音量：刚调过（1s 内）沿用本地值，否则回到播放源真实音量
  double _effectiveVolume(PlayerViewSource src) {
    if (_volume != null &&
        DateTime.now().difference(_lastRotary) <= const Duration(seconds: 1)) {
      return _volume!.clamp(0.0, 1.0);
    }
    return src.volume.clamp(0.0, 1.0);
  }

  void _onVolumePageChanged(double v) {
    if (!mounted) return;
    _lastRotary = DateTime.now();
    setState(() => _volume = v);
    _volumeSendTimer?.cancel();
    _volumeSendTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      widget.sourceBuilder().setVolume(_volume ?? 0.5);
    });
  }

  void _openMoreSheet() {
    Haptics.tick();
    showFullDialog<void>(
      context: context,
      builder: (_) => _PlayerSettingsSheet(
        sourceBuilder: widget.sourceBuilder,
        onOpenEffects: () {
          Haptics.tick();
          Navigator.of(context, rootNavigator: true).pop();
          openSoundEffectsPage(context);
        },
      ),
    );
  }

  void _onRingPanStart(DragStartDetails d, double size) {
    setState(() => _ringPressed = true);
    // 防抖：起始只记录按点，不立即把进度跳到按点角度——轻扫/掠过圆环
    // 不应触发进度拉动，位移过阈值后才以按点角度进入调节
    _panOrigin = d.localPosition;
  }

  void _onRingPanUpdate(DragUpdateDetails d, double size) {
    final origin = _panOrigin;
    if (origin == null) return;
    if (!_scrubActive) {
      if ((d.localPosition - origin).distance < _ringScrubSlop) return;
      if (widget.sourceBuilder().duration <= 0) return;
      Haptics.tick();
      final pos = _angleToProgress(origin, size);
      setState(() {
        _scrubActive = true;
        _scrubTarget = pos;
      });
      _sendSeekThrottled(pos);
      return;
    }
    final pos = _angleToProgress(d.localPosition, size);
    setState(() => _scrubTarget = pos);
    _sendSeekThrottled(pos);
  }

  void _onRingPanEnd() {
    setState(() {
      _ringPressed = false;
      _scrubActive = false;
      _panOrigin = null;
    });
    _seekSendTimer?.cancel();
    _seekSendTimer = null;
    final target = _scrubTarget;
    setState(() => _scrubTarget = null);
    if (target != null) _sendSeek(target);
  }

  /// pan/tap/长按被其它手势（如翻页）抢占时的复位；scrub 态残留会让
  /// 进度环卡在拖拽值不再跟随播放
  void _onRingPanCancel() {
    _seekSendTimer?.cancel();
    _seekSendTimer = null;
    setState(() {
      _scrubActive = false;
      _panOrigin = null;
      _scrubTarget = null;
      // 长按接力场景按下反馈由长按自身管理
      if (!_longSeeking) _ringPressed = false;
    });
  }

  void _onRingLongPressStart(LongPressStartDetails d, double size) {
    if (widget.sourceBuilder().duration <= 0) return;
    _longSeekForward = d.localPosition.dx >= size / 2;
    setState(() {
      _ringPressed = true;
      _longSeeking = true;
    });
    _startLongSeek();
  }

  void _onRingLongPressMoveUpdate(LongPressMoveUpdateDetails d, double size) {
    final forward = d.localPosition.dx >= size / 2;
    if (forward != _longSeekForward) {
      _longSeekForward = forward;
      _startLongSeek();
    }
  }

  void _onRingLongPressEnd() {
    _longSeekTimer?.cancel();
    _longSeekTimer = null;
    if (mounted) {
      setState(() {
        _longSeeking = false;
        _ringPressed = false;
      });
    }
  }

  void _startLongSeek() {
    _longSeekTimer?.cancel();
    _doLongSeek();
    _longSeekTimer = Timer.periodic(const Duration(milliseconds: 600), (_) {
      _doLongSeek();
    });
  }

  void _doLongSeek() {
    final src = widget.sourceBuilder();
    if (src.duration <= 0) return;
    final delta = _longSeekForward ? 10.0 : -10.0;
    final target = (src.position + delta).clamp(0.0, src.duration);
    src.seekTo(target);
    Haptics.tick();
  }

  void _sendSeek(double pos) {
    final src = widget.sourceBuilder();
    if (src.duration <= 0) return;
    src.seekTo(pos * src.duration);
  }

  void _sendSeekThrottled(double pos) {
    _seekSendTimer?.cancel();
    _seekSendTimer = Timer(const Duration(milliseconds: 120), () {
      if (_scrubTarget != null) _sendSeek(pos);
    });
  }

  static double _angleToProgress(Offset p, double size) {
    final dx = p.dx - size / 2;
    final dy = p.dy - size / 2;
    var a = math.atan2(dy, dx) + math.pi / 2;
    if (a < 0) a += 2 * math.pi;
    return (a / (2 * math.pi)).clamp(0.0, 1.0);
  }

  /// 播放错误浮层提示：错误变化时通过 SnackBar 告知用户（避免静默失败）
  void _syncError(String? error) {
    if (error == _lastShownError) return;
    _lastShownError = error;
    if (error == null || error.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final msg = tr(error);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final src = widget.sourceBuilder();
    final s = context.watchScale();
    final ringSize = 92 * s;
    _syncError(src.error);

    // build 内不写 _volume 字段（纯渲染），按静默时长实时推导显示音量
    final volume = _effectiveVolume(src);
    final displayProgress =
        _scrubTarget ??
        ((src.duration > 0) ? (src.position / src.duration) : 0.0);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          SafeArea(
            left: false,
            right: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(4 * s, 2 * s, 4 * s, 8 * s),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12 * s),
                    child: Column(
                      children: [
                        if (src.hasTrack)
                          SizedBox(
                            width: double.infinity,
                            child: _MarqueeText(
                              src.title ?? '',
                              style: TextStyle(
                                fontSize: 17.5 * s,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          )
                        else if (widget.emptyActionLabel == null)
                          SizedBox(
                            width: double.infinity,
                            child: _MarqueeText(
                              tr(widget.emptyText),
                              style: TextStyle(
                                fontSize: 13 * s,
                                fontWeight: FontWeight.w700,
                                color: Colors.white.withValues(alpha: 0.5),
                              ),
                            ),
                          ),
                        if (!src.hasTrack && widget.emptyActionLabel != null)
                          PressableScale(
                            pressScale: 0.92,
                            child: FilledButton.tonal(
                              onPressed: widget.onEmptyAction,
                              style: FilledButton.styleFrom(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 14 * s,
                                  vertical: 6 * s,
                                ),
                                minimumSize: Size(0, 30 * s),
                              ),
                              child: Text(
                                tr(widget.emptyActionLabel!),
                                style: TextStyle(fontSize: 12 * s),
                              ),
                            ),
                          ),
                        if (src.hasTrack) ...[
                          SizedBox(height: 2 * s),
                          if (src.mvPhase != null) ...[
                            SizedBox(
                              width: double.infinity,
                              child: _MarqueeText(
                                src.mvPhase!,
                                style: TextStyle(
                                  fontSize: 11 * s,
                                  fontWeight: FontWeight.w500,
                                  color: kPlayerAccent.withValues(alpha: 0.9),
                                ),
                              ),
                            ),
                            SizedBox(height: 2 * s),
                          ],
                          SizedBox(height: 2 * s),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.showCloudBadge) ...[
                                Icon(
                                  Icons.cloud_outlined,
                                  size: 10 * s,
                                  color: Colors.white.withValues(alpha: 0.45),
                                ),
                                SizedBox(width: 3.5 * s),
                              ],
                              Flexible(
                                child: _MarqueeText(
                                  src.artist ?? '',
                                  style: TextStyle(
                                    fontSize: 11 * s,
                                    color: Colors.white.withValues(alpha: 0.6),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  SizedBox(height: 3 * s),
                  Row(
                    children: [
                      SizedBox(
                        width: 44 * s,
                        child: _sideBtn(
                          s: s,
                          icon: Icons.skip_previous_rounded,
                          onTap: src.prev,
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: GestureDetector(
                            onTap: src.toggle,
                            onTapDown: (_) =>
                                setState(() => _ringPressed = true),
                            onTapUp: (_) =>
                                setState(() => _ringPressed = false),
                            onTapCancel: _onRingPanCancel,
                            onPanStart: (d) => _onRingPanStart(d, ringSize),
                            onPanUpdate: (d) => _onRingPanUpdate(d, ringSize),
                            onPanEnd: (_) => _onRingPanEnd(),
                            onPanCancel: _onRingPanCancel,
                            onLongPressStart: (d) =>
                                _onRingLongPressStart(d, ringSize),
                            onLongPressMoveUpdate: (d) =>
                                _onRingLongPressMoveUpdate(d, ringSize),
                            onLongPressEnd: (_) => _onRingLongPressEnd(),
                            onLongPressCancel: _onRingPanCancel,
                            child: SizedBox(
                              width: ringSize,
                              height: ringSize,
                              // 只缩放进度圆环：封面/图标放在独立层不参与缩放；
                              // 关闭 Stack 裁剪，放大后的圆环可超出原边界
                              child: Stack(
                                fit: StackFit.expand,
                                clipBehavior: Clip.none,
                                children: [
                                  AnimatedScale(
                                    scale: _scrubActive
                                        ? 1.12
                                        : _ringPressed
                                            ? 1.06
                                            : 1.0,
                                    duration:
                                        const Duration(milliseconds: 160),
                                    curve: Curves.easeOutCubic,
                                    child: CustomPaint(
                                      painter: _RingPainter(
                                        progress: displayProgress,
                                        strokeWidth:
                                            (_scrubActive ? 6.0 : 4.5) * s,
                                      ),
                                    ),
                                  ),
                                  Padding(
                                    padding: EdgeInsets.all(2.5 * s),
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        ClipOval(child: _cover(src.cover)),
                                        if (src.resolving)
                                          SizedBox(
                                            width: ringSize * 0.3,
                                            height: ringSize * 0.3,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.5 * s,
                                              color: Colors.white.withValues(
                                                alpha: 0.92,
                                              ),
                                            ),
                                          )
                                        else
                                          PlayPauseMorphIcon(
                                            playing: src.isPlaying,
                                            size: ringSize * 0.42,
                                            color: Colors.white,
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 44 * s,
                        child: _sideBtn(
                          s: s,
                          icon: Icons.skip_next_rounded,
                          onTap: src.next,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 2 * s),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12 * s),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        if (src.liked != null)
                          _bottomBtn(
                            s: s,
                            icon: src.liked!
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            color: src.liked!
                                ? kPlayerAccent
                                : Colors.white.withValues(alpha: 0.85),
                            onTap: src.like,
                            tooltip: tr('喜欢'),
                          ),
                        if (src.fromDaily)
                          _bottomBtn(
                            s: s,
                            iconWidget: SizedBox(
                              width: 21 * s,
                              height: 21 * s,
                              child: CustomPaint(
                                painter: _DislikeStrokePainter(
                                  color: Colors.white.withValues(alpha: 0.85),
                                ),
                                child: Icon(
                                  Icons.favorite_border_rounded,
                                  size: 19 * s,
                                  color: Colors.white.withValues(alpha: 0.85),
                                ),
                              ),
                            ),
                            onTap: () async {
                              final ok = await src.dislike();
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(ok
                                      ? tr('已减少此类推荐')
                                      : tr('请先登录后使用每日推荐')),
                                  duration: const Duration(seconds: 1),
                                ),
                              );
                            },
                            tooltip: tr('不喜欢'),
                          ),
                        _bottomBtn(
                          s: s,
                          icon: volume <= 0
                              ? Icons.volume_off_rounded
                              : volume < 0.5
                              ? Icons.volume_down_rounded
                              : Icons.volume_up_rounded,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => PlayerVolumePage(
                                initial: volume,
                                onChanged: _onVolumePageChanged,
                              ),
                            ),
                          ),
                          tooltip: tr('音量'),
                        ),
                        _bottomBtn(
                          s: s,
                          icon: Icons.apps_rounded,
                          onTap: _openMoreSheet,
                          tooltip: tr('更多（播放模式/倍速）'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_longSeeking)
            Align(
              alignment: Alignment.topCenter,
              child: Container(
                margin: EdgeInsets.only(top: 8 * s),
                padding: EdgeInsets.symmetric(
                  horizontal: 12 * s,
                  vertical: 5 * s,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(18 * s),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_longSeekForward) ...[
                      Icon(Icons.fast_rewind_rounded, size: 14 * s),
                      SizedBox(width: 5 * s),
                    ],
                    Text(
                      _longSeekForward ? '+10s' : '-10s',
                      style: TextStyle(fontSize: 11.5 * s),
                    ),
                    if (_longSeekForward) ...[
                      SizedBox(width: 5 * s),
                      Icon(Icons.fast_forward_rounded, size: 14 * s),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _cover(CoverRef cover) {
    if (!cover.isEmpty) {
      if (cover.filePath != null && cover.filePath!.isNotEmpty) {
        return Image.file(
          File(cover.filePath!),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const _CoverFallback(),
        );
      }
      if (cover.url != null && cover.url!.isNotEmpty) {
        return Image.network(
          cover.url!,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const _CoverFallback(),
        );
      }
    }
    return const _CoverFallback();
  }

  Widget _sideBtn({
    required double s,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return PressableScale(
      pressScale: 0.88,
      child: IconButton(
        onPressed: onTap,
        icon: Icon(
          icon,
          size: 28 * s,
          color: Colors.white.withValues(alpha: 0.92),
        ),
        padding: EdgeInsets.all(4 * s),
        constraints: BoxConstraints(minWidth: 44 * s, minHeight: 44 * s),
      ),
    );
  }

  Widget _bottomBtn({
    required double s,
    IconData? icon,
    Widget? iconWidget,
    required VoidCallback onTap,
    Color color = Colors.white,
    String? tooltip,
  }) {
    return PressableScale(
      pressScale: 0.88,
      child: IconButton(
        onPressed: onTap,
        icon: iconWidget ?? Icon(icon, size: 21 * s, color: color),
        tooltip: tooltip,
        padding: EdgeInsets.all(6 * s),
        constraints: BoxConstraints(minWidth: 44 * s, minHeight: 44 * s),
      ),
    );
  }
}

// 播放设置：与音效页统一的阶梯列表布局（标签行 + 胶囊组行 + 瘦长条入口）
class _PlayerSettingsSheet extends StatefulWidget {
  const _PlayerSettingsSheet({required this.sourceBuilder, this.onOpenEffects});

  final PlayerViewSource Function() sourceBuilder;

  final VoidCallback? onOpenEffects;

  @override
  State<_PlayerSettingsSheet> createState() => _PlayerSettingsSheetState();
}

class _PlayerSettingsSheetState extends State<_PlayerSettingsSheet> {
  static const _speedSteps = [0.75, 1.0, 1.25, 1.5, 2.0];

  static String _speedLabel(double s) =>
      s == s.roundToDouble() ? '${s.toStringAsFixed(1)}x' : '${s}x';

  static String _modeLabel(int m) => switch (m) {
    1 => tr('单曲循环'),
    2 => tr('随机播放'),
    _ => tr('列表循环'),
  };

  static IconData _modeIcon(int m) => switch (m) {
    2 => Icons.shuffle_rounded,
    1 => Icons.repeat_one_rounded,
    _ => Icons.repeat_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final src = widget.sourceBuilder();
    final rows = <(Widget, double)>[
      (_sheetLabel(tr('播放模式'), s), 30.0),
      (
        Wrap(
          spacing: 7 * s,
          runSpacing: 7 * s,
          alignment: WrapAlignment.center,
          children: [
            for (var m = 0; m < 3; m++)
              _sheetChip(
                s: s,
                active: src.playMode == m,
                onTap: () {
                  src.setMode(m);
                  Haptics.tick();
                  setState(() {});
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _modeIcon(m),
                      size: 14.5 * s,
                      color: src.playMode == m
                          ? kPlayerAccent
                          : Colors.white.withValues(alpha: 0.7),
                    ),
                    SizedBox(width: 4.5 * s),
                    Text(
                      _modeLabel(m),
                      style: TextStyle(
                        fontSize: 11.5 * s,
                        color: src.playMode == m
                            ? kPlayerAccent
                            : Colors.white.withValues(alpha: 0.85),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        64.0,
      ),
      if (src.speed != null) ...[
        (_sheetLabel(tr('倍速'), s), 30.0),
        (
          Wrap(
            spacing: 7 * s,
            runSpacing: 7 * s,
            alignment: WrapAlignment.center,
            children: [
              for (final v in _speedSteps)
                _sheetChip(
                  s: s,
                  active: (src.speed! - v).abs() < 0.01,
                  onTap: () {
                    src.setSpeed(v);
                    Haptics.tick();
                    setState(() {});
                  },
                  child: Text(
                    _speedLabel(v),
                    style: TextStyle(
                      fontSize: 11.5 * s,
                      fontWeight: FontWeight.w600,
                      color: (src.speed! - v).abs() < 0.01
                          ? kPlayerAccent
                          : Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                ),
            ],
          ),
          64.0,
        ),
      ],
      if (src.onlineQuality != null)
        (
          PressableScale(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _openQualityPage(context),
              child: Container(
                height: 46 * s,
                padding: EdgeInsets.symmetric(horizontal: 12 * s),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(23 * s),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.high_quality_rounded,
                      size: 18 * s,
                      color: Colors.white.withValues(alpha: 0.9),
                    ),
                    SizedBox(width: 10 * s),
                    Expanded(
                      child: Text(
                        tr('播放音质'),
                        style: TextStyle(
                          fontSize: 13 * s,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      qualityLabel(src.currentQuality ?? src.onlineQuality),
                      style: TextStyle(
                        fontSize: 12 * s,
                        fontWeight: FontWeight.w600,
                        color: kPlayerAccent,
                      ),
                    ),
                    SizedBox(width: 4 * s),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 15 * s,
                      color: Colors.white.withValues(alpha: 0.4),
                    ),
                  ],
                ),
              ),
            ),
          ),
          54.0,
        ),
      if (src.supportsSoundEffects)
        (
          PressableScale(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onOpenEffects,
              child: Container(
                height: 46 * s,
                padding: EdgeInsets.symmetric(horizontal: 12 * s),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(23 * s),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.graphic_eq_rounded,
                      size: 18 * s,
                      color: Colors.white.withValues(alpha: 0.9),
                    ),
                    SizedBox(width: 10 * s),
                    Expanded(
                      child: Text(
                        tr('均衡器 · 音效调节'),
                        style: TextStyle(
                          fontSize: 13 * s,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 15 * s,
                      color: Colors.white.withValues(alpha: 0.4),
                    ),
                  ],
                ),
              ),
            ),
          ),
          54.0,
        ),
    ];
    return Scaffold(
      backgroundColor: const Color(0xFF101014),
      body: SafeArea(
        child: SteppedListView(
          itemCount: rows.length,
          itemBuilder: (context, i) => rows[i].$1,
          rowExtent: (i) => rows[i].$2,
          header: PageTitleHeader(tr('播放设置')),
        ),
      ),
    );
  }

  void _openQualityPage(BuildContext context) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => _QualityPage(sourceBuilder: widget.sourceBuilder),
      ),
    );
  }

  Widget _sheetLabel(String text, double s) => Text(
    text,
    style: TextStyle(
      fontSize: 10 * s,
      fontWeight: FontWeight.w600,
      color: Colors.white.withValues(alpha: 0.45),
    ),
  );

  Widget _sheetChip({
    required double s,
    required bool active,
    required VoidCallback onTap,
    required Widget child,
  }) {
    return PressableScale(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: EdgeInsets.symmetric(horizontal: 11 * s, vertical: 6.5 * s),
          decoration: BoxDecoration(
            color: active
                ? kPlayerAccent.withValues(alpha: 0.18)
                : Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(15 * s),
            border: Border.all(
              color: active ? kPlayerAccent : Colors.transparent,
              width: 1,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 在线音质全档选择页：与移动端音质菜单同构——逐档探测 + 体积显示 +
/// 探测收尾后假音质剔除（保留当前播放档）。
class _QualityPage extends StatefulWidget {
  const _QualityPage({required this.sourceBuilder});

  final PlayerViewSource Function() sourceBuilder;

  @override
  State<_QualityPage> createState() => _QualityPageState();
}

class _QualityPageState extends State<_QualityPage> {
  List<String> _options = const [];
  Map<String, QualitySizeInfo> _sizes = const {};
  bool _probing = false;
  bool _switching = false;
  Timer? _pollTimer;
  int _doneExtras = 0;
  bool _reloadedAfterProbe = false;

  @override
  void initState() {
    super.initState();
    _loadOptions();
    _pollTimer = Timer.periodic(
      const Duration(milliseconds: 600),
      (_) => _poll(),
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadOptions() async {
    List<String> opts;
    try {
      opts = await widget.sourceBuilder().qualityOptions();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    setState(() => _options = opts);
  }

  void _poll() {
    if (!mounted) return;
    final src = widget.sourceBuilder();
    final probing = src.qualityMenuProbing;
    if (probing) {
      _doneExtras = 0;
    } else {
      _doneExtras++;
      // 探测收尾后补拉三轮体积（补探直链/HEAD 结果晚到），随后停表
      if (_doneExtras >= 3) _pollTimer?.cancel();
      if (!_reloadedAfterProbe) {
        _reloadedAfterProbe = true;
        // 后台探测可能补出了声明档之外的可用档，收尾后重拉一次档位
        _loadOptions();
      }
    }
    src.qualitySizes().then<void>((sizes) {
      if (!mounted) return;
      setState(() {
        _probing = probing;
        _sizes = sizes;
      });
    }).catchError((_) {
      // 体积查询失败不影响档位选择；下一轮轮询重试
    });
  }

  /// 探测收尾后仍无体积的档位视为假音质（声明了但解析不出直链、
  /// 元数据也无体积），从列表剔除，对齐移动端/桌面端规则。
  /// 体积尚未就绪（_sizes 为空）或探测中时不过滤，避免误伤。
  List<String> get _visibleOptions {
    final cur = _currentQuality;
    if (_probing || _sizes.isEmpty) return _options;
    return _options
        .where((q) => _sizes.containsKey(q) || q == cur)
        .toList(growable: false);
  }

  String? get _currentQuality {
    final src = widget.sourceBuilder();
    return src.currentQuality ?? src.onlineQuality;
  }

  Future<void> _onPick(String q) async {
    final cur = _currentQuality;
    if (_switching || q == cur) return;
    Haptics.tick();
    setState(() => _switching = true);
    String? failure;
    try {
      // 同曲续播重播，耗时数秒；轮询持续刷新当前档与体积
      final ok = await widget.sourceBuilder().switchQuality(q);
      if (!ok) failure = tr('切换音质失败');
    } catch (e) {
      failure = tr('切换音质失败：{e}', {'e': e});
    }
    if (!mounted) return;
    setState(() => _switching = false);
    if (failure != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(failure), duration: const Duration(seconds: 2)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final visible = _visibleOptions;
    final cur = _currentQuality;
    final rows = <Widget>[
      for (final q in visible)
        _QualityRow(
          s: s,
          label: qualityLabel(q),
          sizeSuffix: _qualitySizeSuffix(q, _sizes),
          active: q == cur,
          busy: _switching && q == cur,
          onTap: () => _onPick(q),
        ),
      if (_probing)
        Padding(
          padding: EdgeInsets.symmetric(vertical: 6 * s),
          child: Text(
            tr('探测中…'),
            style: TextStyle(
              fontSize: 11 * s,
              color: Colors.white.withValues(alpha: 0.45),
            ),
          ),
        ),
    ];
    return Scaffold(
      backgroundColor: const Color(0xFF101014),
      body: SafeArea(
        child: SteppedListView(
          itemCount: rows.length,
          itemBuilder: (context, i) => rows[i],
          header: PageTitleHeader(tr('播放音质')),
        ),
      ),
    );
  }
}

class _QualityRow extends StatelessWidget {
  const _QualityRow({
    required this.s,
    required this.label,
    required this.sizeSuffix,
    required this.active,
    required this.busy,
    required this.onTap,
  });

  final double s;
  final String label;
  final String sizeSuffix;
  final bool active;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 46 * s,
          padding: EdgeInsets.symmetric(horizontal: 12 * s),
          decoration: BoxDecoration(
            color: active
                ? kPlayerAccent.withValues(alpha: 0.18)
                : Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(23 * s),
            border: Border.all(
              color: active ? kPlayerAccent : Colors.transparent,
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '$label$sizeSuffix',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13 * s,
                    fontWeight: FontWeight.w600,
                    color: active
                        ? kPlayerAccent
                        : Colors.white.withValues(alpha: 0.85),
                  ),
                ),
              ),
              if (busy)
                SizedBox(
                  width: 13 * s,
                  height: 13 * s,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: kPlayerAccent,
                  ),
                )
              else if (active)
                Icon(
                  Icons.check_rounded,
                  size: 16 * s,
                  color: kPlayerAccent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _compactSize(int bytes) {
  final mb = bytes / 1024 / 1024;
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(1)}G';
  if (mb >= 1) return '${mb.toStringAsFixed(1)}M';
  final kb = bytes / 1024;
  if (kb >= 1) return '${kb.round()}K';
  return '${bytes}B';
}

String _qualitySizeSuffix(String q, Map<String, QualitySizeInfo> sizes) {
  final info = sizes[q];
  if (info == null) return '';
  return ' · ${_compactSize(info.bytes)}';
}

class _DislikeStrokePainter extends CustomPainter {
  final Color color;
  const _DislikeStrokePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(size.width * 0.14, size.height * 0.14),
      Offset(size.width * 0.86, size.height * 0.86),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _DislikeStrokePainter old) => old.color != color;
}

class _CoverFallback extends StatelessWidget {
  const _CoverFallback();

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Container(
      color: const Color(0xFF1A1A1E),
      child: Icon(
        Icons.music_note_rounded,
        size: 30 * s,
        color: Colors.white.withValues(alpha: 0.35),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress, this.strokeWidth = 4});

  final double progress;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = Colors.white.withValues(alpha: 0.14);
    canvas.drawArc(rect, 0, 2 * math.pi, false, track);

    final p = progress.clamp(0.0, 1.0);
    if (p > 0.001) {
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..color = kPlayerAccent;
      canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * p, false, arc);
    }
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.strokeWidth != strokeWidth;
}

class _MarqueeText extends StatefulWidget {
  const _MarqueeText(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<_MarqueeText>
    with SingleTickerProviderStateMixin {
  static const double _gapBase = 30;
  static const double _speed = 26;
  static const _headPause = Duration(milliseconds: 1400);

  late final AnimationController _c = AnimationController(vsync: this);

  @override
  void didUpdateWidget(covariant _MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 文案变化（切歌）：停止旧滚动并归零，避免沿用上一首的滚动周期/相位
    if (oldWidget.text != widget.text) {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return LayoutBuilder(
      builder: (context, constraints) {
        final boxW = constraints.maxWidth;
        final tp = TextPainter(
          text: TextSpan(text: widget.text, style: widget.style),
          maxLines: 1,
          textDirection: TextDirection.ltr,
        )..layout();
        final textW = tp.width;
        final textH = tp.height;
        tp.dispose();
        if (boxW <= 0 || textW <= boxW || widget.text.isEmpty) {
          _c.stop();
          return Text(
            widget.text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: widget.style,
          );
        }
        final travel = textW + _gapBase * s;
        final scrollMs = (travel / (_speed * s) * 1000).round();
        _c.duration = _headPause + Duration(milliseconds: scrollMs);
        if (!_c.isAnimating) _c.repeat();
        final pauseFrac =
            _headPause.inMilliseconds / _c.duration!.inMilliseconds;
        return ClipRect(
          child: SizedBox(
            width: boxW,
            height: textH,
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final frac = _c.value <= pauseFrac
                    ? 0.0
                    : ((_c.value - pauseFrac) / (1 - pauseFrac)).clamp(
                        0.0,
                        1.0,
                      );
                return Stack(
                  children: [
                    Positioned(
                      left: -frac * travel,
                      top: 0,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(widget.text, maxLines: 1, style: widget.style),
                          SizedBox(width: _gapBase * s),
                          Text(widget.text, maxLines: 1, style: widget.style),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class PlayerVolumePage extends StatefulWidget {
  const PlayerVolumePage({
    super.key,
    required this.initial,
    required this.onChanged,
  });

  final double initial;
  final ValueChanged<double> onChanged;

  @override
  State<PlayerVolumePage> createState() => _PlayerVolumePageState();
}

class _PlayerVolumePageState extends State<PlayerVolumePage> {
  static const _crownStep = 0.04;

  late double _v = widget.initial.clamp(0.0, 1.0).toDouble();
  Timer? _closeTimer;
  StreamSubscription<RotaryEvent>? _rotarySub;
  final RotaryQuantizer _rotary = RotaryQuantizer();

  @override
  void initState() {
    super.initState();
    _rotarySub = rotaryEvents.listen(_onRotary);
    _armAutoClose();
  }

  @override
  void dispose() {
    _rotarySub?.cancel();
    _closeTimer?.cancel();
    super.dispose();
  }

  void _armAutoClose() {
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    });
  }

  void _update(double v, {bool haptic = true}) {
    final next = v.clamp(0.0, 1.0).toDouble();
    if (haptic) Haptics.tick();
    setState(() => _v = next);
    widget.onChanged(next);
    _armAutoClose();
  }

  void _onRotary(RotaryEvent event) {
    if (!mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final steps = _rotary.add(event);
    if (steps == 0) return;
    _update(_v + steps * _crownStep);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final barWidth = 64 * s;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Text(
              tr('音量'),
              style: TextStyle(
                fontSize: 12.5 * s,
                color: Colors.white.withValues(alpha: 0.55),
              ),
            ),
            SizedBox(height: 8 * s),
            Expanded(
              child: LayoutBuilder(
                builder: (context, cons) {
                  final barHeight = cons.maxHeight
                      .clamp(0.0, 240 * s)
                      .toDouble();
                  double valueFromY(double dy) =>
                      (1 - dy / barHeight).clamp(0.0, 1.0).toDouble();
                  return Center(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (d) => _update(
                        valueFromY(d.localPosition.dy),
                        haptic: false,
                      ),
                      onPanStart: (d) => _update(
                        valueFromY(d.localPosition.dy),
                        haptic: false,
                      ),
                      onPanUpdate: (d) => _update(
                        valueFromY(d.localPosition.dy),
                        haptic: false,
                      ),
                      child: Container(
                        width: barWidth,
                        height: barHeight,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(barWidth / 2),
                        ),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: barHeight * _v.clamp(0.0, 1.0),
                              child: ColoredBox(color: kPlayerAccent),
                            ),
                            Text(
                              '${(_v * 100).round()}',
                              style: TextStyle(
                                fontSize: 34 * s,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                                shadows: const [
                                  Shadow(color: Colors.black45, blurRadius: 8),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
