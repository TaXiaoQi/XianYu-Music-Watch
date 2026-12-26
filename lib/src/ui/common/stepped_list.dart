import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/haptics.dart';
import 'press_scale.dart';
import 'rotary_input.dart';
import 'theme_colors.dart';
import 'watch_fit.dart';

part 'stepped_list_painters.dart';
part 'stepped_list_slot.dart';
part 'stepped_list_widgets.dart';

/// 功能条统一胶囊底色：近黑的深灰，贴近 WearOS 系统设置暗色菜单（对齐系统风格）
class PageTitleHeader extends StatelessWidget {
  const PageTitleHeader(
    this.title, {
    super.key,
    this.showBack = false,
    this.trailing,
  });

  final String title;
  final bool showBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 4 * s),
      child: Row(
        children: [
          SizedBox(width: 48 * s, child: showBack ? const BackButton() : null),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15 * s,
                height: 1.2,
                fontWeight: FontWeight.w700,
                color: Colors.white.withValues(alpha: 0.9),
              ),
            ),
          ),
          SizedBox(width: 48 * s, child: trailing ?? const SizedBox.shrink()),
        ],
      ),
    );
  }
}

/// 圆屏/方屏通用阶梯列表。
class SteppedListView extends StatefulWidget {
  const SteppedListView({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.header,
    this.headerExtent = 56,
    this.rotaryGuard,
    this.rowExtent,
    this.rowSpacing,
    this.rowPadding,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  final Widget? header;
  final double headerExtent;

  final bool Function()? rotaryGuard;

  /// 可选：按行覆盖内容槽高（逻辑高度 ×s 为像素）。
  /// null 行回落 60 标准胶囊高；卡片/滑条等高内容行用它避免被钳制。
  final double? Function(int index)? rowExtent;

  /// 可选：覆盖行距系数（槽高 × spacing，默认 1.0），加大行间隙用
  final double? rowSpacing;

  /// 可选：覆盖行左右留白（逻辑值，默认圆屏 8 / 方屏 6），加宽梯形整体用
  final double? rowPadding;

  @override
  State<SteppedListView> createState() => _SteppedListViewState();
}

class _SteppedListViewState extends State<SteppedListView> {
  static const double _pitchBase = 60;

  static const double _capsuleH = 56;

  /// 行距系数：压排布局中行高 = 胶囊×s×scale×此系数，间距绑定相邻
  /// 条的实际尺寸（缩得越小占位越窄），WearOS 观感的间隙来源
  double get _rowSpacing => widget.rowSpacing ?? 1.06;

  static const double _minScale = 0.26;

  /// 相邻 0.72、隔行 0.47，三行外 0.37、四行外 0.32 渐进压平到 0.26 谷底
  static const double _decayTau = 1.28;
  static const double _decayPow = 2.1;

  /// 三行开外压向的谷底：d=4 起压满。抬到 0.42 保证边缘行保持
  /// 可读的半尺寸直到滑出屏幕（系统列表观感），不会缩成碎条消失
  static const double _farScale = 0.42;

  double _viewportH = 0;
  double _startPad = 0;
  double _scale = 1.0;

  /// 统一槽位几何（WearOS ScalingLazyColumn 模式）：槽高不随缩放变化，
  /// 缩放/透明度只作用在槽内视觉上。滚动范围、构建范围、绘制位置
  /// 三者天然一致，列表两端不存在布局漂移，行永远不会被错误裁掉。
  List<double> _slotTops = const [];
  List<double> _slotHeights = const [];

  final ScrollController _scroll = ScrollController();
  late final RotaryScroller _rotary;

  Timer? _settleTimer;

  int _hapticRow = 0;

  DateTime _lastRotaryAt = DateTime.fromMillisecondsSinceEpoch(0);

  DateTime _lastCrownTickAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 滚动条显隐走独立 ValueNotifier：显隐切换只重建滚动条小部件，
  /// 不再 setState 整棵列表（避免重跑 LayoutBuilder/_computeSlots/item 树）。
  final ValueNotifier<double> _thumbLevel = ValueNotifier(0);
  Timer? _thumbHideTimer;

  void _showThumb() {
    _thumbHideTimer?.cancel();
    _thumbLevel.value = 1.0;
  }

  void _scheduleThumbHide() {
    _thumbHideTimer?.cancel();
    _thumbHideTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) _thumbLevel.value = 0.0;
    });
  }

  @override
  void initState() {
    super.initState();
    _rotary = RotaryScroller(
      controller: _scroll,
      stepPixelsBuilder: () => 40 * _scale,
      shouldHandle: () {
        if (!mounted || !_scroll.hasClients) return false;
        if (ModalRoute.of(context)?.isCurrent != true) return false;
        final guard = widget.rotaryGuard;
        return guard == null || guard();
      },
      onSteps: (_) {
        _lastRotaryAt = DateTime.now();
        _settleTimer?.cancel();
        _settleTimer = Timer(
          const Duration(milliseconds: 60),
          () => _settleToGrid(feedback: true),
        );
      },
    )..attach();
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _thumbHideTimer?.cancel();
    _thumbLevel.dispose();
    _rotary.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ── 槽位几何 ─────────────────────────────────────────────

  bool get _round {
    if (context.isRoundWatch) return true;
    final mq = MediaQuery.sizeOf(context);
    return mq.width > 0 &&
        mq.height > 0 &&
        ((mq.width / mq.height) - 1).abs() < 0.08;
  }

  bool get _hasHeader => widget.header != null;
  double get _headerBand => (_hasHeader ? widget.headerExtent : 0.0) * _s;
  double get _s => context.watchScale();
  double get _nomPitch => _pitchBase * _s;

  double _capsuleOf(int row) => widget.rowExtent?.call(row) ?? _capsuleH;

  /// 槽高：定距，不随缩放变化（滚动/构建/吸附坐标系）
  double _slotOf(int row) => _capsuleOf(row) * _s;

  /// 锚定焦点行的实时压缩布局（旧版观感的绘制层）：行高跟随缩放、
  /// 间距绑定相邻条尺寸。从分数锚点行向两侧外推，吸附后焦点行严格
  /// 居中；仅用于绘制位移/缩放/亮度，滚动/构建/吸附仍在定距槽坐标系，
  /// 列表两端不存在参考布局漂移，行不会因裁剪消失。
  // 复用的工作数组：滚动帧只在窗口长度 m 变化时重新分配，
  // 避免每个滚动 offset 分配 7 个 List<double> 造成 GC 压力。
  List<double> _posWork = <double>[];
  List<double> _hWork = <double>[];
  List<double> _scWork = <double>[];
  List<double> _centersOut = <double>[];
  List<double> _scalesOut = <double>[];
  List<double> _heightsOut = <double>[];

  ({int lo, List<double> centers, List<double> scales, List<double> heights})?
  _paintCache;
  double _paintCacheOffset = double.negativeInfinity;
  int _paintCacheCount = -1;
  double _paintCacheScale = -1;
  double _paintCacheVh = -1;
  double _paintCachePad = -1;
  bool _paintCacheRound = false;
  double _paintCacheSpacing = -1;
  double? Function(int)? _paintCacheRowExtent;

  /// 视口中心对应的分数档位：按定距槽位表插值。行高可变时与线性档距
  /// 不一致，必须以槽位表为准——吸附偏移由槽位表导出，此处同源插值
  /// 才能保证吸附点 a 恰为整数、焦点行像素级居中、列表尾部不漂移。
  /// 槽位中心单调递增，二分查找 O(log n)。
  double _anchorRank(double offset) {
    final n = widget.itemCount;
    if (n == 0 || _slotTops.length != n) return 0;
    final c = offset + _viewportH / 2;
    var lo = 0;
    var hi = n - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      final cm = _slotTops[mid] + _slotHeights[mid] / 2;
      if (cm <= c) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    if (lo >= n - 1) return (n - 1).toDouble();
    final c0 = _slotTops[lo] + _slotHeights[lo] / 2;
    final c1 = _slotTops[lo + 1] + _slotHeights[lo + 1] / 2;
    final denom = c1 - c0;
    final f = denom <= 0 ? 0.0 : ((c - c0) / denom).clamp(0.0, 1.0);
    return lo + f;
  }

  /// 只计算焦点行上下各 8 行窗口的压排布局（下标相对 lo 存于窗口数组中）。
  /// 长列表滚动时每帧只做 O(1) 窗口计算，不再按列表总长分配/遍历。
  ({int lo, List<double> centers, List<double> scales, List<double> heights})
  _paintLayout(double offset) {
    final n = widget.itemCount;
    final s = _s;
    final round = _round;
    final spacing = _rowSpacing;
    final rowExtent = widget.rowExtent;
    final cached = _paintCache;
    if (_paintCacheOffset == offset &&
        _paintCacheCount == n &&
        _paintCacheScale == s &&
        _paintCacheVh == _viewportH &&
        _paintCachePad == _startPad &&
        _paintCacheRound == round &&
        _paintCacheSpacing == spacing &&
        identical(_paintCacheRowExtent, rowExtent) &&
        cached != null) {
      return cached;
    }
    var lo = 0;
    var centers = const <double>[];
    var scales = const <double>[];
    var heights = const <double>[];
    if (n > 0 && round && _viewportH > 0) {
      final vh = _viewportH;
      final pitch0 = _nomPitch;
      // 分数锚点 a ∈ [0, n-1]：从槽位表插值，吸附后 a 为整数，
      // 焦点行精确居中
      final a = _anchorRank(offset);
      final i0 = a.floor().clamp(0, n - 1);
      final f = a - i0;
      lo = math.max(0, i0 - 8);
      final hi = math.min(n - 1, i0 + 9);
      final m = hi - lo + 1;
      if (_posWork.length != m) {
        _posWork = List<double>.filled(m, 0.0);
        _hWork = List<double>.filled(m, 0.0);
        _scWork = List<double>.filled(m, 1.0);
        _scalesOut = List<double>.filled(m, 1.0);
        _centersOut = List<double>.filled(m, 0.0);
        _heightsOut = List<double>.filled(m, 0.0);
      }
      final pos = _posWork;
      final h = _hWork;
      final sc = _scWork;
      for (var k = 0; k < m; k++) {
        pos[k] = vh / 2 + (lo + k - a) * pitch0;
      }
      for (var it = 0; it < 5; it++) {
        for (var k = 0; k < m; k++) {
          sc[k] = _scaleFromDist((pos[k] - vh / 2).abs() / pitch0);
          h[k] = _capsuleOf(lo + k) * s * sc[k] * spacing;
        }
        final h0 = h[i0 - lo];
        final h1 = h[math.min(i0 + 1, n - 1) - lo];
        final boundary = vh / 2 + (0.5 - f) * (h0 + h1) / 2;
        // 边界到相邻行中心 = 中心距的一半（(h0+h1)/4），吸附点 f=0 时
        // 焦点行精确落在视口中心
        var down = boundary - (h0 + h1) / 4;
        for (var j = i0; j >= lo; j--) {
          if (j < i0) down -= (h[j - lo] + h[j - lo + 1]) / 2;
          pos[j - lo] = down;
        }
        var up = boundary + (h0 + h1) / 4;
        for (var j = i0 + 1; j <= hi; j++) {
          if (j > i0 + 1) up += (h[j - lo] + h[j - lo - 1]) / 2;
          pos[j - lo] = up;
        }
      }
      final c = _centersOut;
      final sc2 = _scalesOut;
      final hh = _heightsOut;
      for (var k = 0; k < m; k++) {
        final row = lo + k;
        final scale = _scaleFromDist((pos[k] - vh / 2).abs() / pitch0);
        sc2[k] = scale;
        hh[k] = _capsuleOf(row) * s * scale * spacing;
        c[k] = pos[k];
      }
      centers = c;
      scales = sc2;
      heights = hh;
    }
    final cache = (lo: lo, centers: centers, scales: scales, heights: heights);
    _paintCache = cache;
    _paintCacheOffset = offset;
    _paintCacheCount = n;
    _paintCacheScale = s;
    _paintCacheVh = _viewportH;
    _paintCachePad = _startPad;
    _paintCacheRound = round;
    _paintCacheSpacing = spacing;
    _paintCacheRowExtent = rowExtent;
    return cache;
  }

  // 槽位表缓存键：只有行数/缩放/起始留白/表头/行高回调变化才 O(n) 重算
  int _slotsCount = -1;
  double _slotsS = -1;
  double _slotsStart = -1;
  double _slotsHeader = -1;
  double? Function(int)? _slotsRowExtent;

  /// 每次构建按缓存键决定是否需要重算槽位表（常态零分配零遍历）
  void _computeSlots() {
    final n = widget.itemCount;
    final hBand = _headerBand;
    if (n == _slotsCount &&
        _s == _slotsS &&
        _startPad == _slotsStart &&
        hBand == _slotsHeader &&
        identical(widget.rowExtent, _slotsRowExtent) &&
        _slotTops.length == n) {
      return;
    }
    final tops = List<double>.filled(n, 0);
    final hs = List<double>.filled(n, 0);
    var acc = _startPad + hBand;
    for (var i = 0; i < n; i++) {
      tops[i] = acc;
      hs[i] = _slotOf(i);
      acc += hs[i];
    }
    _slotTops = tops;
    _slotHeights = hs;
    _slotsCount = n;
    _slotsS = _s;
    _slotsStart = _startPad;
    _slotsHeader = hBand;
    _slotsRowExtent = widget.rowExtent;
  }

  // _scaleFromDist 在 [0,16] 上的 4096 等分查找表（整数 d 恰为格点），
  // 消除每帧数百次 math.pow 调用；格间线性插值误差 < 1e-5。
  static final List<double> _scaleLut = List<double>.generate(
    4097,
    (i) => _scaleFromDistRaw(i * 16.0 / 4096),
  );

  double _scaleFromDist(double d) {
    if (d >= 0 && d <= 16) {
      final f = d * 256.0;
      final i = f.floor();
      if (i >= 4096) return _scaleLut[4096];
      final frac = f - i;
      final a = _scaleLut[i];
      return a + (_scaleLut[i + 1] - a) * frac;
    }
    return _scaleFromDistRaw(d);
  }

  static double _scaleFromDistRaw(double d) {
    final base =
        (_minScale +
                (1 - _minScale) /
                    (1 + math.pow(d / _decayTau, _decayPow).toDouble()))
            .clamp(_minScale, 1.0)
            .toDouble();
    if (d <= 2) return base;
    // 三行开外整体再压小：从原曲线值渐进压向更低谷底 _farScale（d=4 压满）
    final t = ((d - 2) / 2).clamp(0.0, 1.0);
    final w = 1 - math.pow(1 - t, 2).toDouble();
    return base + (_farScale - base) * w;
  }

  int _focusRow(double offset) {
    final n = widget.itemCount;
    if (n <= 0 || _slotTops.length != n) return 0;
    // 最近槽位中心 = 分数锚点四舍五入（二分求锚点，替代整表线性扫描）
    return _anchorRank(offset).round().clamp(0, n - 1);
  }

  double _snapFor(int row) {
    if (row >= _slotTops.length) return 0;
    final maxO = _scroll.hasClients
        ? math.max(_scroll.position.maxScrollExtent, 0.0)
        : 0.0;
    final target = _slotTops[row] + _slotHeights[row] / 2 - _viewportH / 2;
    return target.clamp(0.0, maxO).toDouble();
  }

  void _settleToGrid({bool feedback = false}) {
    if (!mounted || !_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    final row = _focusRow(_scroll.offset);
    final target = _snapFor(row).clamp(0.0, max).toDouble();
    if ((target - _scroll.offset).abs() > 0.5) {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 65),
        curve: Curves.easeOutCubic,
      );
    }
    if (feedback) _crownTick(row);
  }

  void _crownTick(int row) {
    final now = DateTime.now();
    if (now.difference(_lastCrownTickAt).inMilliseconds < 35) return;
    if (row == _hapticRow) return;
    _lastCrownTickAt = now;
    _hapticRow = row;
    unawaited(Haptics.tick());
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    _scale = s;
    final round = context.isRoundWatch;
    final header = widget.header;
    final headerBand = header == null ? 0.0 : widget.headerExtent * s;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportH = constraints.maxHeight;
        final rowPad = widget.rowPadding ?? (round ? 4.0 : 6.0) * s;
        final rowW = math.max(0.0, constraints.maxWidth - 2 * rowPad);
        // 端部对称留白：首行 o=0 恰好居中、末行 o=max 恰好居中，
        // 吸附目标全部落在 [0, max] 内，无需任何求解。
        final endPad = ((viewportH - _slotOf(0)) / 2).clamp(
          0.0,
          double.infinity,
        );
        final startPad = math.max(0.0, endPad - headerBand);
        final tailPad = widget.itemCount > 0
            ? ((viewportH - _slotOf(widget.itemCount - 1)) / 2).clamp(
                0.0,
                double.infinity,
              )
            : endPad;
        _viewportH = viewportH;
        _startPad = startPad;
        _computeSlots();
        return Stack(
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n is ScrollEndNotification) {
                  _scheduleThumbHide();
                } else {
                  _showThumb();
                }
                if (n is! ScrollEndNotification) return false;
                if (!_scroll.hasClients) return false;
                if (DateTime.now().difference(_lastRotaryAt) <
                    const Duration(milliseconds: 200)) {
                  return false;
                }
                _settleToGrid();
                return false;
              },
              child: ListView.builder(
                controller: _scroll,
                physics: _SnapPhysics(snap: _nearestGridOffset),
                padding: EdgeInsets.fromLTRB(0, startPad, 0, tailPad),
                // 列表视口被 SafeArea 内缩（圆屏上下各 ~60px），默认框内
                // 裁剪会让边缘行在物理屏幕边缘之前 ~60px 处被裁掉、提前
                // 消失。关闭裁剪让行画满到物理屏幕边缘（系统列表观感），
                // 圆屏物理切角即最终边界。
                clipBehavior: Clip.none,
                // 压排使远处行的绘制间距远小于槽位间距（绘制在视口内的
                // 行，其槽位可能在数档之外），构建缓存必须覆盖这一偏差：
                // 2 倍视口保证「画得下的行必已构建」，边缘行不会凭空消失
                scrollCacheExtent: ScrollCacheExtent.pixels(viewportH * 2),
                // 三项全关：自动包装层（RepaintBoundary/AutomaticKeepAlive/
                // IndexedSemantics）尺寸 = 槽位，其默认 hitTest 的
                // size.contains 会把落在槽外的视觉触点拦在 _SlotBox 之前，
                // 导致滚动后点击错位。关掉后 _SlotBox 直接成为 Sliver 子项，
                // 命中绕过才能生效，实现"点哪儿触发哪儿"。
                addRepaintBoundaries: false,
                addAutomaticKeepAlives: false,
                addSemanticIndexes: false,
                itemCount: widget.itemCount + (header != null ? 1 : 0),
                itemBuilder: (context, i) => _buildItem(
                  context,
                  i,
                  header: header,
                  headerBand: headerBand,
                  startPad: startPad,
                  round: round,
                  rowPad: rowPad,
                  rowW: rowW,
                  s: s,
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: ValueListenableBuilder<double>(
                  valueListenable: _thumbLevel,
                  child: CustomPaint(
                    painter: _ScrollThumbPainter(
                      controller: _scroll,
                      strokeWidth: 3.5 * s,
                      round: round,
                    ),
                  ),
                  builder: (context, level, child) => AnimatedOpacity(
                    opacity: level,
                    duration: const Duration(milliseconds: 250),
                    child: child,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildItem(
    BuildContext context,
    int i, {
    required Widget? header,
    required double headerBand,
    required double startPad,
    required bool round,
    required double rowPad,
    required double rowW,
    required double s,
  }) {
    if (header != null && i == 0) {
      return AnimatedBuilder(
        animation: _scroll,
        child: SizedBox(
          height: headerBand,
          child: Center(child: header),
        ),
        builder: (context, child) {
          // 表头跟随首行压排位置：贴在首行上方滚动
          var dy = 0.0;
          if (round && widget.itemCount > 0 && _scroll.hasClients) {
            final lay = _paintLayout(_scroll.offset);
            final k = -lay.lo; // 首行在窗口内时的下标
            if (k >= 0 && k < lay.centers.length) {
              final headerTopLive =
                  lay.centers[k] - lay.heights[k] / 2 - 4 * s - headerBand;
              dy = headerTopLive - (startPad - _scroll.offset);
            }
          }
          return Transform.translate(offset: Offset(0, dy), child: child);
        },
      );
    }
    final row = header != null ? i - 1 : i;
    return AnimatedBuilder(
      animation: _scroll,
      child: RepaintBoundary(child: widget.itemBuilder(context, row)),
      builder: (context, child) {
        final offset = _scroll.hasClients ? _scroll.offset : 0.0;
        final slotH = _slotOf(row);
        final cap = _capsuleOf(row);
        double alpha = 1.0;
        double scale = 1.0;
        var dy = 0.0;
        if (round) {
          // 旧版压排观感：行高跟随缩放、间距绑定相邻条尺寸。
          // 绘制中心来自锚定焦点行的实时压缩布局；位移 =
          // 压排中心 − 定距槽中心。缩放/亮度跟随压排位置，
          // 无级连续。
          final lay = _paintLayout(offset);
          final k = row - lay.lo;
          if (k >= 0 && k < lay.scales.length) {
            scale = lay.scales[k];
            final painted = lay.centers[k];
            final slotCenter = _slotTops[row] + slotH / 2 - offset;
            dy = painted - slotCenter;
            final kx = ((scale - _farScale) / (1.0 - _farScale)).clamp(
              0.0,
              1.0,
            );
            alpha = 0.45 + 0.55 * kx;
          } else {
            // 窗口外（构建缓存区边缘）：按最远行观感兜底
            scale = _farScale;
            alpha = 0.45;
          }
        }
        // 视觉在槽内居中缩放 + 压排布局位移；透明度只是视觉，不拦命中
        return _SlotBox(
          slotHeight: slotH,
          childHeight: cap * s,
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: rowPad),
              child: Transform.scale(
                scale: scale,
                child: SizedBox(
                  width: rowW,
                  height: cap * s,
                  child: Center(
                    child: alpha >= 1
                        ? child
                        : Opacity(opacity: alpha, child: child),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  double _nearestGridOffset(double offset) {
    if (!_scroll.hasClients) return offset;
    final row = _focusRow(offset);
    return _snapFor(
      row,
    ).clamp(0.0, _scroll.position.maxScrollExtent).toDouble();
  }
}
