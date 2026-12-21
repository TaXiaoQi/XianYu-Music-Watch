part of 'play_page_body.dart';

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
                  unawaited(Haptics.tick());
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
                    unawaited(Haptics.tick());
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
      backgroundColor: kBackgroundDeep,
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
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
