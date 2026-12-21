part of 'settings_view.dart';

class _LibraryPage extends ConsumerStatefulWidget {
  const _LibraryPage();

  @override
  ConsumerState<_LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<_LibraryPage> {
  bool _scanning = false;

  Future<void> _scanNow() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      await ref.read(libraryProvider.notifier).scanAllFolders();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('扫描完成')),
            duration: const Duration(seconds: 1),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('扫描失败：{e}', {'e': localizeError(e)})),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    return _SteppedPage(
      title: tr('本地库'),
      rows: [
        _actionRow(
          s: s,
          icon: _scanning
              ? SizedBox(
                  width: 18 * s,
                  height: 18 * s,
                  child: CircularProgressIndicator(strokeWidth: 2 * s),
                )
              : Icon(Icons.refresh_rounded, size: 24 * s),
          title: tr('立即扫描'),
          onTap: _scanning ? null : _scanNow,
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.audio_file_rounded, size: 24 * s),
          title: tr('扫描格式'),
          subtitle: settings.scanFormats.isEmpty
              ? tr('未选择')
              : settings.scanFormats.join(' / '),
          onTap: () => _pickScanFormats(context, settings),
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.timer_outlined, size: 24 * s),
          title: tr('最短时长'),
          subtitle: tr('过滤铃声等短音频'),
          trailing: Text(
            settings.libraryMinDurationSeconds <= 0
                ? tr('不过滤')
                : '${settings.libraryMinDurationSeconds}s',
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          onTap: () => _pickMinDuration(context, settings),
        ),
        _actionRow(
          s: s,
          icon: Icon(Icons.sd_storage_outlined, size: 24 * s),
          title: tr('最小文件大小'),
          subtitle: tr('过滤体积过小的音频'),
          trailing: Text(
            settings.libraryMinFileSizeMb <= 0
                ? tr('不过滤')
                : '${_formatMb(settings.libraryMinFileSizeMb)} MB',
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          onTap: () => _pickMinFileSize(context, settings),
        ),
      ],
    );
  }
}

/// 外观设置：承载「功能页排序」，长按条目拖动调整顺序，改动即时保存
/// （对齐桌面端「外观 → 侧边栏管理」的即时生效行为）
class _AppearancePage extends ConsumerStatefulWidget {
  const _AppearancePage();

  @override
  ConsumerState<_AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends ConsumerState<_AppearancePage> {
  final ScrollController _scroll = ScrollController();
  late final RotaryScroller _rotary;
  double _scale = 1.0;

  /// 拖动进行中时暂停表冠滚动，避免与拖动自动滚动互相抢占
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _rotary = RotaryScroller(
      controller: _scroll,
      stepPixelsBuilder: () => 36 * _scale,
      shouldHandle: () =>
          mounted && !_dragging && ModalRoute.of(context)?.isCurrent == true,
      // 量化节流后每步一次轻震动（不再每个原始事件都震）
      onSteps: (_) => Haptics.tick(),
    )..attach();
  }

  @override
  void dispose() {
    _rotary.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onReorder(int oldIndex, int newIndex) {
    // onReorderItem 的 newIndex 已自动校正下移场景，无需手动 -1
    final ids = normalizeHubEntryOrder(
      ref.read(settingsProvider).valueOrNull?.hubEntryOrder,
    );
    if (oldIndex < 0 ||
        oldIndex >= ids.length ||
        newIndex < 0 ||
        newIndex >= ids.length ||
        oldIndex == newIndex) {
      return;
    }
    final moved = ids.removeAt(oldIndex);
    ids.insert(newIndex, moved);
    unawaited(Haptics.tick());
    // 即时保存，与桌面端 applyOrder 行为一致
    unawaited(ref.read(settingsProvider.notifier).setHubEntryOrder(ids));
  }

  Future<void> _restoreDefault() async {
    await ref
        .read(settingsProvider.notifier)
        .setHubEntryOrder(List<String>.from(kDefaultHubEntryOrder));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('已恢复默认顺序')),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  Widget _proxyDecorator(Widget child, int index, Animation<double> animation) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = Curves.easeOut.transform(animation.value);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: kAccent.withValues(alpha: 0.10 * t),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: kAccent.withValues(alpha: 0.45 * t),
              width: 1.5,
            ),
          ),
          child: child,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    _scale = s;
    final ids = normalizeHubEntryOrder(
      ref.watch(settingsProvider).valueOrNull?.hubEntryOrder,
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            ReorderableListView.builder(
              scrollController: _scroll,
              padding: EdgeInsets.fromLTRB(6 * s, 4 * s, 6 * s, 10 * s),
              header: Column(
                children: [
                  PageTitleHeader(tr('外观设置')),
                  SizedBox(height: 2 * s),
                  Text(
                    tr('长按拖动调整顺序'),
                    style: TextStyle(
                      fontSize: 11 * s,
                      color: Colors.white.withValues(alpha: 0.45),
                    ),
                  ),
                ],
              ),
              footer: Padding(
                padding: EdgeInsets.only(top: 4 * s),
                child: SteppedTile(
                  leading: Icon(
                    Icons.restart_alt_rounded,
                    size: 22 * s,
                    color: kAccent,
                  ),
                  title: tr('恢复默认顺序'),
                  onTap: _restoreDefault,
                ),
              ),
              itemCount: ids.length,
              onReorderStart: (_) => _dragging = true,
              onReorderEnd: (_) => _dragging = false,
              onReorderItem: _onReorder,
              proxyDecorator: _proxyDecorator,
              itemBuilder: (context, i) {
                final id = ids[i];
                return KeyedSubtree(
                  key: ValueKey<String>(id),
                  child: Container(
                    margin: EdgeInsets.symmetric(vertical: 3 * s),
                    height: 50 * s,
                    child: SteppedTile(
                      leading: SteppedLeadCircle(
                        color: kBorderGrey,
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 15 * s,
                            fontWeight: FontWeight.w700,
                            color: Colors.white.withValues(alpha: 0.7),
                          ),
                        ),
                      ),
                      title: tr(kHubEntryLabels[id] ?? id),
                      trailing: Icon(
                        Icons.drag_handle_rounded,
                        size: 20 * s,
                        color: Colors.white.withValues(alpha: 0.35),
                      ),
                    ),
                  ),
                );
              },
            ),
            Positioned(top: 2 * s, left: 2 * s, child: const BackChip()),
          ],
        ),
      ),
    );
  }
}
