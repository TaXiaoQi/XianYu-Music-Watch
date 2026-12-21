import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:wearable_rotary/wearable_rotary.dart';

/// 表冠旋转事件量化器。
class RotaryQuantizer {
  RotaryQuantizer({
    this.pxPerStep = 48,
    this.minInterval = const Duration(milliseconds: 70),
  });

  final double pxPerStep;

  final Duration minInterval;

  double _acc = 0;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  int add(RotaryEvent event) {
    final dir = event.direction == RotaryDirection.clockwise ? 1 : -1;
    final m = (event.magnitude ?? pxPerStep).clamp(0.0, 64.0).toDouble();
    if (dir * _acc < 0) _acc = 0;
    _acc += dir * m;
    _acc = _acc.clamp(-3 * pxPerStep, 3 * pxPerStep).toDouble();
    final now = DateTime.now();
    if (now.difference(_last) < minInterval) return 0;
    _last = now;
    var steps = (_acc.abs() / pxPerStep).floor();
    if (steps < 1) return 0;
    if (steps > 2) steps = 2;
    _acc -= dir * steps * pxPerStep;
    return dir * steps;
  }
}

/// 页面级表冠滚动统一封装：
/// - 复用 [RotaryQuantizer] 做步进量化与节流（与播放页/音量页手感一致）；
/// - 绑定一个 [ScrollController]，按量化步数滚动，可选回调用于震动/吸附/手动滚动锁定；
/// - [shouldHandle] 供页面按「当前路由可见 / 手势守卫 / 拖拽中」等条件拦截。
///
/// 使用方在 initState 调 [attach]，在 dispose 调 [dispose]。
class RotaryScroller {
  RotaryScroller({
    required this.controller,
    this.pixelsPerStep = 36,
    this.stepPixelsBuilder,
    this.minInterval = const Duration(milliseconds: 70),
    this.shouldHandle,
    this.onSteps,
  });

  final ScrollController controller;

  /// 每个量化步进对应的滚动像素（逻辑像素，调用方自行按 s 缩放后传入）
  final double pixelsPerStep;

  /// 动态步长（如按当前屏幕缩放系数计算）；非空时优先于 [pixelsPerStep]
  final double Function()? stepPixelsBuilder;

  final Duration minInterval;
  final bool Function()? shouldHandle;
  final void Function(int steps)? onSteps;

  StreamSubscription<RotaryEvent>? _sub;
  RotaryQuantizer? _quantizer;

  void attach() {
    if (_sub != null) return;
    _quantizer = RotaryQuantizer(minInterval: minInterval);
    _sub = rotaryEvents.listen(_onEvent);
  }

  void _onEvent(RotaryEvent event) {
    if (!controller.hasClients) return;
    final guard = shouldHandle;
    if (guard != null && !guard()) return;
    final q = _quantizer;
    if (q == null) return;
    final steps = q.add(event);
    if (steps == 0) return;
    final pos = controller.position;
    if (!pos.hasContentDimensions) return;
    final step = stepPixelsBuilder?.call() ?? pixelsPerStep;
    final target = (pos.pixels + steps * step)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent)
        .toDouble();
    if ((target - pos.pixels).abs() < 0.5) return;
    controller.jumpTo(target);
    onSteps?.call(steps);
  }

  void dispose() {
    unawaited(_sub?.cancel());
    _sub = null;
  }
}
