part of 'play_page_body.dart';

/// 在线音质全档选择页：与移动端音质菜单同构——逐档探测 + 体积显示 +
/// 探测收尾后假音质剔除（保留当前播放档）。
class _QualityPage extends StatefulWidget {
  const _QualityPage({required this.sourceBuilder});

  final PlayerViewSource Function() sourceBuilder;

  @override
  State<_QualityPage> createState() => _QualityPageState();
}

class _QualityPageState extends State<_QualityPage> {
  List<String> _options = const [];
  Map<String, QualitySizeInfo> _sizes = const {};
  bool _probing = false;
  bool _switching = false;
  bool _sizesBusy = false;
  bool _loadingOptions = false;
  Timer? _pollTimer;
  int _doneExtras = 0;
  bool _reloadedAfterProbe = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadOptions());
    _pollTimer = Timer.periodic(
      const Duration(milliseconds: 600),
      (_) => _poll(),
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadOptions() async {
    if (_loadingOptions) return;
    _loadingOptions = true;
    List<String> opts;
    try {
      opts = await widget.sourceBuilder().qualityOptions();
    } catch (e) {
      AppLog.debug('play', '读取音质选项失败: $e');
      return;
    } finally {
      _loadingOptions = false;
    }
    if (!mounted) return;
    setState(() => _options = opts);
  }

  void _poll() {
    if (!mounted || _sizesBusy) return;
    final src = widget.sourceBuilder();
    final probing = src.qualityMenuProbing;
    if (probing) {
      _doneExtras = 0;
    } else {
      _doneExtras++;
      // 探测收尾后补拉三轮体积（补探直链/HEAD 结果晚到），随后停表
      if (_doneExtras >= 3) _pollTimer?.cancel();
      if (!_reloadedAfterProbe) {
        _reloadedAfterProbe = true;
        // 后台探测可能补出了声明档之外的可用档，收尾后重拉一次档位
        unawaited(_loadOptions());
      }
    }
    // 单飞：qualitySizes 可能包含最长 20s 的探测等待，600ms 轮询不得叠加请求
    _sizesBusy = true;
    unawaited(
      src
          .qualitySizes()
          .then<void>((sizes) {
            if (!mounted) return;
            setState(() {
              _probing = probing;
              _sizes = sizes;
            });
          })
          .catchError((_) {
            // 体积查询失败不影响档位选择；下一轮轮询重试
          })
          .whenComplete(() => _sizesBusy = false),
    );
  }

  /// 探测收尾后仍无体积的档位视为假音质（声明了但解析不出直链、
  /// 元数据也无体积），从列表剔除，对齐移动端/桌面端规则。
  /// 体积尚未就绪（_sizes 为空）或探测中时不过滤，避免误伤。
  List<String> get _visibleOptions {
    final cur = _currentQuality;
    if (_probing || _sizes.isEmpty) return _options;
    return _options
        .where((q) => _sizes.containsKey(q) || q == cur)
        .toList(growable: false);
  }

  String? get _currentQuality {
    final src = widget.sourceBuilder();
    return src.currentQuality ?? src.onlineQuality;
  }

  Future<void> _onPick(String q) async {
    final cur = _currentQuality;
    if (_switching || q == cur) return;
    unawaited(Haptics.tick());
    setState(() => _switching = true);
    String? failure;
    try {
      // 同曲续播重播，耗时数秒；轮询持续刷新当前档与体积
      final ok = await widget.sourceBuilder().switchQuality(q);
      if (!ok) failure = tr('切换音质失败');
    } catch (e) {
      failure = tr('切换音质失败：{e}', {'e': localizeError(e)});
    }
    if (!mounted) return;
    setState(() => _switching = false);
    if (failure != null) {
      showWatchToast(context, failure);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final visible = _visibleOptions;
    final cur = _currentQuality;
    final rows = <Widget>[
      for (final q in visible)
        _QualityRow(
          s: s,
          label: qualityLabel(q),
          sizeSuffix: _qualitySizeSuffix(q, _sizes),
          active: q == cur,
          busy: _switching && q == cur,
          onTap: () => _onPick(q),
        ),
      if (_probing)
        Padding(
          padding: EdgeInsets.symmetric(vertical: 6 * s),
          child: Text(
            tr('探测中…'),
            style: TextStyle(
              fontSize: 11 * s,
              color: Colors.white.withValues(alpha: 0.45),
            ),
          ),
        ),
    ];
    return Scaffold(
      backgroundColor: kBackgroundDeep,
      body: SafeArea(
        child: SteppedListView(
          itemCount: rows.length,
          itemBuilder: (context, i) => rows[i],
          header: PageTitleHeader(tr('播放音质')),
        ),
      ),
    );
  }
}

class _QualityRow extends StatelessWidget {
  const _QualityRow({
    required this.s,
    required this.label,
    required this.sizeSuffix,
    required this.active,
    required this.busy,
    required this.onTap,
  });

  final double s;
  final String label;
  final String sizeSuffix;
  final bool active;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 46 * s,
          padding: EdgeInsets.symmetric(horizontal: 12 * s),
          decoration: BoxDecoration(
            color: active
                ? kPlayerAccent.withValues(alpha: 0.18)
                : Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(23 * s),
            border: Border.all(
              color: active ? kPlayerAccent : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '$label$sizeSuffix',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13 * s,
                    fontWeight: FontWeight.w600,
                    color: active
                        ? kPlayerAccent
                        : Colors.white.withValues(alpha: 0.85),
                  ),
                ),
              ),
              if (busy)
                SizedBox(
                  width: 13 * s,
                  height: 13 * s,
                  child: const CircularProgressIndicator(
                    strokeWidth: 2,
                    color: kPlayerAccent,
                  ),
                )
              else if (active)
                Icon(Icons.check_rounded, size: 16 * s, color: kPlayerAccent),
            ],
          ),
        ),
      ),
    );
  }
}

String _compactSize(int bytes) {
  final mb = bytes / 1024 / 1024;
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(1)}G';
  if (mb >= 1) return '${mb.toStringAsFixed(1)}M';
  final kb = bytes / 1024;
  if (kb >= 1) return '${kb.round()}K';
  return '${bytes}B';
}

String _qualitySizeSuffix(String q, Map<String, QualitySizeInfo> sizes) {
  final info = sizes[q];
  if (info == null) return '';
  return ' · ${_compactSize(info.bytes)}';
}
