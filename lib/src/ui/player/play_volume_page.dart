part of 'play_page_body.dart';

/// 播放音量调节页。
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
    unawaited(_rotarySub?.cancel());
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
    if (haptic) unawaited(Haptics.tick());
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
                              child: const ColoredBox(color: kPlayerAccent),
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
