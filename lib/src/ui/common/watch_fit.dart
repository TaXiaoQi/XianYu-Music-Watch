import 'package:flutter/material.dart';

import '../../core/screen_shape.dart';
import '../../i18n/i18n.dart';

/// 表盘适配缩放与圆屏判定（UI/表现层专用，依赖 I18nScope 与屏幕探测）。
extension WatchFitContext on BuildContext {
  double watchScale() {
    // 几乎所有页面/组件都通过 watchScale 取缩放系数：顺带建立语言作用域依赖，
    // 语言切换后当前可见页面原地重建，无需重建 MaterialApp（不清空导航栈）。
    I18nScope.of(this);
    return (MediaQuery.sizeOf(this).shortestSide / 200).clamp(0.85, 1.30);
  }
}

extension WatchShapeContext on BuildContext {
  bool get isRoundWatch => WatchScreenShape.isRound;
}
