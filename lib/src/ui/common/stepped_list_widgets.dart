part of 'stepped_list.dart';

/// 圆屏/方屏通用圆形返回钮（设置子页与联动页共用，替代各处复制的 _backChip）
class BackChip extends StatelessWidget {
  const BackChip({super.key, this.scale});

  /// 不传则按 [WatchFitContext.watchScale] 取当前缩放
  final double? scale;

  @override
  Widget build(BuildContext context) {
    final s = scale ?? context.watchScale();
    return PressableScale(
      pressScale: 0.88,
      child: Material(
        color: Colors.white.withValues(alpha: 0.08),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: Builder(
          builder: (context) => InkWell(
            onTap: () => Navigator.of(context).maybePop(),
            child: Padding(
              padding: EdgeInsets.all(9 * s),
              child: Icon(
                Icons.arrow_back_rounded,
                size: 18 * s,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 胶囊容器组件。
class SteppedPill extends StatelessWidget {
  const SteppedPill({super.key, this.onTap, this.child, this.color});

  final VoidCallback? onTap;
  final Widget? child;

  /// 胶囊底色，null 回落统一深灰实底（对齐系统设置暗色风格）
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(999);
    // 胶囊底色必须画在行子树内（DecoratedBox），随整行的 Opacity/Transform
    // 一起淡出缩放。Ink 的装饰挂在祖先 Material 上绘制，绕过行的 Opacity
    // saveLayer —— 远行会变成「全浓度纯条 + 内容已淡出」的裂图。
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? kSteppedTileBg,
        borderRadius: shape,
      ),
      child: child,
    );
    if (onTap == null) return box;
    return PressableScale(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(onTap: onTap, borderRadius: shape, child: box),
      ),
    );
  }
}

/// 阶梯列表行瓦片组件。
class SteppedTile extends StatelessWidget {
  const SteppedTile({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.titleColor,
    this.subtitleColor,
    this.backgroundColor,
  });

  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? titleColor;
  final Color? subtitleColor;

  /// 胶囊底色，null 回落统一深灰实底 + 白字（系统设置暗色风）
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    // leading 与 trailing 同时存在时预留量相加，否则 trailing 会压住文字
    final textReserve =
        (leading != null ? 48.0 * s : 0.0) +
        (trailing != null ? 28.0 * s : 0.0);
    return SteppedPill(
      onTap: onTap,
      color: backgroundColor,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 3 * s, vertical: 2 * s),
        child: LayoutBuilder(
          builder: (context, c) {
            // 每侧预留最多 0.42 宽，杜绝 padding 吞掉整个文字区
            final reserve = math.min(
              textReserve,
              math.max(0.0, c.maxWidth * 0.42),
            );
            return Stack(
              children: [
                Positioned.fill(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: reserve),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 17 * s,
                              height: 1.25,
                              fontWeight: FontWeight.w600,
                              color: titleColor ?? Colors.white,
                            ),
                          ),
                          if (subtitle != null) ...[
                            SizedBox(height: 2 * s),
                            Text(
                              subtitle ?? '',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12 * s,
                                height: 1.2,
                                color:
                                    subtitleColor ??
                                    Colors.white.withValues(alpha: 0.5),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (leading != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: EdgeInsets.only(left: 4 * s),
                          child: leading,
                        ),
                        SizedBox(width: 12 * s),
                      ],
                    ),
                  ),
                if (trailing != null)
                  Align(alignment: Alignment.centerRight, child: trailing),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 行首圆形图标底座。
class SteppedLeadCircle extends StatelessWidget {
  const SteppedLeadCircle({super.key, this.color = kPureWhite, this.child});

  final Color color;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Container(
      width: 40 * s,
      height: 40 * s,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: child,
    );
  }
}
