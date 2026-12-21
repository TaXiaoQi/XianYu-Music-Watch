import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:wearable_rotary/wearable_rotary.dart';

import '../../core/application_logger.dart';
import '../../core/haptics.dart';
import '../../core/watch_fit.dart';
import '../../i18n/i18n.dart';
import '../../player/online_quality_probe.dart';
import '../common/full_dialog.dart';
import '../common/play_pause_icon.dart';
import '../common/press_scale.dart';
import '../common/rotary_input.dart';
import '../common/stepped_list.dart';
import '../common/theme_colors.dart';
import 'effects_page.dart';
import 'player_source.dart';
import 'quality_label.dart';

part 'play_marquee.dart';
part 'play_painters.dart';
part 'play_quality_page.dart';
part 'play_settings_sheet.dart';
part 'play_volume_page.dart';

const Color kPlayerAccent = kAccent;

/// 播放页主体组件。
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
    unawaited(_rotarySub?.cancel());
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
    unawaited(Haptics.tick());
    final src = widget.sourceBuilder();
    _lastRotary = DateTime.now();
    unawaited(
      Navigator.of(context)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => PlayerVolumePage(
                initial: _effectiveVolume(src),
                onChanged: _onVolumePageChanged,
              ),
            ),
          )
          .whenComplete(() => _volumePageOpen = false),
    );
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
    unawaited(Haptics.tick());
    unawaited(
      showFullDialog<void>(
        context: context,
        builder: (_) => _PlayerSettingsSheet(
          sourceBuilder: widget.sourceBuilder,
          onOpenEffects: () {
            unawaited(Haptics.tick());
            Navigator.of(context, rootNavigator: true).pop();
            openSoundEffectsPage(context);
          },
        ),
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
      unawaited(Haptics.tick());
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
    unawaited(Haptics.tick());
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
      final msg = localizeError(error);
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
              padding: EdgeInsets.fromLTRB(
                4 * s,
                2 * s,
                4 * s,
                (src.hasTrack ? 8 : 4) * s,
              ),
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
                                  vertical: 4 * s,
                                ),
                                minimumSize: Size(0, 26 * s),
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
                                    duration: const Duration(milliseconds: 160),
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
                                  content: Text(
                                    ok ? tr('已减少此类推荐') : tr('请先登录后使用每日推荐'),
                                  ),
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
      final filePath = cover.filePath;
      if (filePath != null && filePath.isNotEmpty) {
        return Image.file(
          File(filePath),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const _CoverFallback(),
        );
      }
      final url = cover.url;
      if (url != null && url.isNotEmpty) {
        return Image.network(
          url,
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
