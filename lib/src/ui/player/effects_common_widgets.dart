part of 'effects_page.dart';

List<Widget> _dspLocked(BuildContext context, List<Widget> children) {
  if (kDspPipelineSupported) return children;
  final s = context.watchScale();
  // 降级态：提示单独成行，每个控件仍各自占一个列表槽（逐行禁用 + 变淡），
  // 不能把整页控件塞进同一个 Column（会撑爆单行槽位且不可用）。
  return [
    _hint(context, tr('当前系统不支持 DSP 音效')),
    SizedBox(height: 10 * s),
    for (final c in children)
      IgnorePointer(child: Opacity(opacity: 0.35, child: c)),
  ];
}

Widget _hint(BuildContext context, String text) {
  final s = context.watchScale();
  return Text(
    text,
    textAlign: TextAlign.center,
    style: TextStyle(
      fontSize: 10.5 * s,
      color: Colors.white.withValues(alpha: 0.42),
    ),
  );
}

class _FxScaffold extends StatelessWidget {
  const _FxScaffold({
    required this.title,
    this.children = const [],
    this.actions = const [],
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  static double _extentOf(
    Widget w, {
    required double rowW,
    required double s,
    required BuildContext context,
  }) {
    // 解包降级态包装，按内部真实控件估算行高
    if (w is IgnorePointer && w.child != null) {
      return _extentOf(w.child!, rowW: rowW, s: s, context: context);
    }
    if (w is Opacity && w.child != null) {
      return _extentOf(w.child!, rowW: rowW, s: s, context: context);
    }
    if (w is _FxSlider) return 50;
    if (w is _FxRow || w is _AdvRow) return 54;
    if (w is _FxSwitchRow) return 50;
    if (w is _FxChoiceRow) return 54;
    if (w is _FxSectionLabel) return 28;
    if (w is Wrap) return _wrapExtent(w, rowW: rowW, s: s, context: context);
    return 54;
  }

  /// Wrap（预设 chip 组）折行后的实际高度：chip 宽度按真实字体测量、
  /// 模拟 Wrap 折行取行数。阶梯列表槽高定距且子树允许溢出绘制，
  /// 低估会把折行后的 chip 画进后续行（圆屏均衡器页预设与滑杆
  /// 叠在一起的根因）。
  static double _wrapExtent(
    Wrap wrap, {
    required double rowW,
    required double s,
    required BuildContext context,
  }) {
    const font = 12.0;
    final chipH = (8 * 2 + font * 1.4) * s + 2;
    final gap = 7 * s;
    var x = 0.0;
    var rows = 0;
    for (final c in wrap.children) {
      if (c is! _FxChip) continue;
      final w = _measureText(c.label, font * s, context) + 26 * s + 2;
      if (x > 0 && x + w > rowW) {
        rows++;
        x = 0;
      }
      x += w + gap;
    }
    if (rows == 0) return 54;
    rows++;
    return rows * chipH + (rows - 1) * gap + 4 * s;
  }

  static double _measureText(String text, double font, BuildContext context) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: font, fontWeight: FontWeight.w600),
      ),
      textDirection: Directionality.of(context),
    )..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    // 与 SteppedListView 内部同源：槽内可用宽 = 屏宽 - 2×行留白
    final rowW =
        MediaQuery.sizeOf(context).width -
        2 * (context.isRoundWatch ? 4.0 : 6.0) * s;
    final rows = <Widget>[];
    final extents = <double>[];
    for (final c in children) {
      // 纯留白 SizedBox 交给阶梯列表的行距节奏，避免出现空槽行
      if (c is SizedBox && c.child == null) continue;
      rows.add(c);
      extents.add(_extentOf(c, rowW: rowW, s: s, context: context));
    }
    if (actions.isNotEmpty) {
      rows.add(
        Row(
          children: [
            for (final (i, a) in actions.indexed) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: a),
            ],
          ],
        ),
      );
      extents.add(48);
    }
    return Scaffold(
      backgroundColor: kBackgroundDeep,
      body: SafeArea(
        child: SteppedListView(
          itemCount: rows.length,
          itemBuilder: (context, i) => rows[i],
          rowExtent: (i) => extents[i],
          header: PageTitleHeader(title),
        ),
      ),
    );
  }
}

class _FxRow extends StatelessWidget {
  const _FxRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Padding(
      padding: EdgeInsets.only(bottom: 8 * s),
      child: PressableScale(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? onTap : null,
          child: Container(
            height: 46 * s,
            padding: EdgeInsets.symmetric(horizontal: 12 * s),
            decoration: BoxDecoration(
              color: enabled
                  ? Colors.white.withValues(alpha: 0.07)
                  : Colors.white.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(23 * s),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18 * s,
                  color: enabled
                      ? Colors.white.withValues(alpha: 0.9)
                      : Colors.white.withValues(alpha: 0.3),
                ),
                SizedBox(width: 10 * s),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13 * s,
                      fontWeight: FontWeight.w600,
                      color: enabled
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.35),
                    ),
                  ),
                ),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 11 * s,
                    color: enabled
                        ? _accent
                        : Colors.white.withValues(alpha: 0.3),
                  ),
                ),
                SizedBox(width: 5 * s),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 15 * s,
                  color: Colors.white.withValues(alpha: enabled ? 0.4 : 0.15),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FxChip extends StatelessWidget {
  const _FxChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return PressableScale(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: EdgeInsets.symmetric(horizontal: 13 * s, vertical: 8 * s),
          decoration: BoxDecoration(
            color: active
                ? _accent.withValues(alpha: 0.18)
                : Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(17 * s),
            border: Border.all(color: active ? _accent : Colors.transparent),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12 * s,
              fontWeight: FontWeight.w600,
              color: active ? _accent : Colors.white.withValues(alpha: 0.85),
            ),
          ),
        ),
      ),
    );
  }
}

/// 标准选择行：一行一个预设，选中态沿用 chip 的 accent 视觉语言
class _FxChoiceRow extends StatelessWidget {
  const _FxChoiceRow({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Padding(
      padding: EdgeInsets.only(bottom: 8 * s),
      child: PressableScale(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 46 * s,
            padding: EdgeInsets.symmetric(horizontal: 12 * s),
            decoration: BoxDecoration(
              color: active
                  ? _accent.withValues(alpha: 0.18)
                  : Colors.white.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(23 * s),
              border: Border.all(color: active ? _accent : Colors.transparent),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13 * s,
                      fontWeight: FontWeight.w600,
                      color: active
                          ? _accent
                          : Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                ),
                if (active)
                  Icon(Icons.check_rounded, size: 17 * s, color: _accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 分组小标题（非交互行）
class _FxSectionLabel extends StatelessWidget {
  const _FxSectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Padding(
      padding: EdgeInsets.only(top: 4 * s, bottom: 8 * s, left: 12 * s),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11 * s,
            fontWeight: FontWeight.w600,
            color: Colors.white.withValues(alpha: 0.45),
          ),
        ),
      ),
    );
  }
}

class _FxSwitchRow extends StatelessWidget {
  const _FxSwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Padding(
      padding: EdgeInsets.only(bottom: 8 * s),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 3 * s),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(22 * s),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5 * s,
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.9),
                ),
              ),
            ),
            SizedBox(
              width: 44 * s,
              child: Switch(
                value: value,
                activeThumbColor: _accent,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: onChanged,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FxSlider extends StatefulWidget {
  const _FxSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.fmt,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String Function(double) fmt;
  final ValueChanged<double> onChanged;

  @override
  State<_FxSlider> createState() => _FxSliderState();
}

class _FxSliderState extends State<_FxSlider> {
  late double _draft = widget.value;
  Timer? _previewTimer;
  double? _pendingPreview;

  @override
  void didUpdateWidget(covariant _FxSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value && widget.value != _draft) {
      _draft = widget.value;
    }
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    super.dispose();
  }

  /// 拖动过程节流回调节点实时生效（约 7 次/秒），避免每帧写盘/DSP 下发
  void _schedulePreview(double v) {
    _pendingPreview = v;
    if (_previewTimer != null) return;
    _previewTimer = Timer(const Duration(milliseconds: 140), () {
      _previewTimer = null;
      final p = _pendingPreview;
      _pendingPreview = null;
      if (p != null && mounted) widget.onChanged(p);
    });
  }

  void _commit(double v) {
    _previewTimer?.cancel();
    _previewTimer = null;
    _pendingPreview = null;
    widget.onChanged(v);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Padding(
      padding: EdgeInsets.only(bottom: 2 * s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 12 * s,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ),
              ),
              Text(
                widget.fmt(_draft),
                style: TextStyle(
                  fontSize: 11.5 * s,
                  fontWeight: FontWeight.w600,
                  color: _accent,
                ),
              ),
            ],
          ),
          SizedBox(
            height: 26 * s,
            child: Slider(
              value: _draft.clamp(widget.min, widget.max),
              min: widget.min,
              max: widget.max,
              divisions: widget.divisions,
              activeColor: _accent,
              inactiveColor: Colors.white.withValues(alpha: 0.14),
              onChanged: (v) {
                setState(() => _draft = v);
                _schedulePreview(v);
              },
              onChangeEnd: (v) {
                unawaited(Haptics.tick());
                _commit(v);
              },
            ),
          ),
        ],
      ),
    );
  }
}
