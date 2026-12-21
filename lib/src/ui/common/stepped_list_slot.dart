part of 'stepped_list.dart';

/// 阶梯列表槽位盒：布局高度取压缩槽高（决定列表总高/裁剪），
/// 命中测试不按槽自身尺寸拦截，而是跟随平移/缩放后的视觉子树 ——
/// 否则 Center/OverflowBox 等中间盒会按槽尺寸 `size.contains` 拦截，
/// 导致点在平移后的视觉胶囊上命中无效。
class _SlotBox extends SingleChildRenderObjectWidget {
  const _SlotBox({
    required this.slotHeight,
    required this.childHeight,
    super.child,
  });

  final double slotHeight;
  final double childHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSlotBox(slotHeight: slotHeight, childHeight: childHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderSlotBox renderObject) {
    renderObject
      ..slotHeight = slotHeight
      ..childHeight = childHeight;
  }
}

class _RenderSlotBox extends RenderProxyBox {
  _RenderSlotBox({required double slotHeight, required double childHeight})
    : _slotHeight = slotHeight,
      _childHeight = childHeight;

  double _slotHeight;
  double _childHeight;

  double get slotHeight => _slotHeight;
  set slotHeight(double value) {
    if (_slotHeight == value) return;
    _slotHeight = value;
    markNeedsLayout();
  }

  double get childHeight => _childHeight;
  set childHeight(double value) {
    if (_childHeight == value) return;
    _childHeight = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final child = this.child;
    size = constraints.constrain(Size(constraints.maxWidth, _slotHeight));
    if (child != null) {
      // 子树按视觉高度布局，允许溢出槽高（Transform.translate 已对位）
      child.layout(
        BoxConstraints(maxWidth: constraints.maxWidth),
        parentUsesSize: true,
      );
    }
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    // 跳过槽自身尺寸拦截：坐标原样传子树（translate/scale 内部会逆变换）
    return hitTestChildren(result, position: position);
  }
}
