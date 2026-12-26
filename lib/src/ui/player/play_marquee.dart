part of 'play_page_body.dart';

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

  String? _measuredText;
  TextStyle? _measuredStyle;
  double _textW = 0;
  double _textH = 0;

  void _measureIfNeeded() {
    if (widget.text == _measuredText && widget.style == _measuredStyle) return;
    final tp = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    _measuredText = widget.text;
    _measuredStyle = widget.style;
    _textW = tp.width;
    _textH = tp.height;
    tp.dispose();
  }

  @override
  void didUpdateWidget(covariant _MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 文案变化（切歌）：停止旧滚动并归零，避免沿用上一首的滚动周期/相位
    if (oldWidget.text != widget.text) {
      _c
        ..stop()
        ..value = 0;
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
        _measureIfNeeded();
        final textW = _textW;
        final textH = _textH;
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
        // OverflowBox 解除父级定宽约束，与原 Stack+Positioned 下 Row
        // 按内容自然宽度排布的行为一致；整体放在缓存 child 中不随帧重建。
        final row = OverflowBox(
          minWidth: 0,
          maxWidth: double.infinity,
          alignment: Alignment.topLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.text, maxLines: 1, style: widget.style),
              SizedBox(width: _gapBase * s),
              Text(widget.text, maxLines: 1, style: widget.style),
            ],
          ),
        );
        return ClipRect(
          child: SizedBox(
            width: boxW,
            height: textH,
            child: AnimatedBuilder(
              animation: _c,
              child: row,
              builder: (context, child) {
                final frac = _c.value <= pauseFrac
                    ? 0.0
                    : ((_c.value - pauseFrac) / (1 - pauseFrac)).clamp(
                        0.0,
                        1.0,
                      );
                // 只更新平移矩阵：静态 Row/Text 子树作为 child 复用，
                // 既不触发 Element 重建也不重新 layout 文本。
                return Transform.translate(
                  offset: Offset(-frac * travel, 0),
                  child: child,
                );
              },
            ),
          ),
        );
      },
    );
  }
}
