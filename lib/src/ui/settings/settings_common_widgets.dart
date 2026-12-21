part of 'settings_view.dart';

Widget _aboutLink(
  double s, {
  required IconData icon,
  required String label,
  required String sub,
  required VoidCallback onTap,
}) {
  return _rowPill(
    s,
    leading: Icon(icon, size: 24 * s, color: kAccent),
    title: label,
    subtitle: sub,
    onTap: onTap,
  );
}

class _SteppedPage extends StatelessWidget {
  const _SteppedPage({this.title = '', required this.rows});

  final String title;

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            SteppedListView(
              itemCount: rows.length,
              itemBuilder: (context, i) => rows[i],
              header: title.isEmpty
                  ? null
                  : Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4 * s),
                      child: Row(
                        children: [
                          const SizedBox(width: 48),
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
                          const SizedBox(width: 48),
                        ],
                      ),
                    ),
            ),
            Positioned(top: 2 * s, left: 2 * s, child: const BackChip()),
          ],
        ),
      ),
    );
  }
}

/// 设置/详情页统一行：内容整体左对齐，前置图标 + 标题/副标题靠左，右侧只留非装饰控件
Widget _rowPill(
  double s, {
  Widget? leading,
  String? title,
  String? subtitle,
  Widget? trailing,
  VoidCallback? onTap,
}) {
  return SteppedPill(
    onTap: onTap,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 5 * s, vertical: 2 * s),
      child: Row(
        children: [
          if (leading != null) ...[leading, SizedBox(width: 12 * s)],
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null)
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16 * s,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                if ((subtitle ?? '').isNotEmpty) ...[
                  SizedBox(height: 2 * s),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5 * s,
                      color: Colors.white.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[SizedBox(width: 8 * s), trailing],
        ],
      ),
    ),
  );
}

Widget _categoryRow({
  required double s,
  required Color color,
  required IconData icon,
  required String title,
  required String subtitle,
  required VoidCallback onTap,
}) {
  return _rowPill(
    s,
    leading: Container(
      width: 44 * s,
      height: 44 * s,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Icon(icon, size: 22 * s, color: Colors.white),
    ),
    title: title,
    subtitle: subtitle,
    onTap: onTap,
  );
}

Widget _switchRow({
  required double s,
  required String title,
  required String subtitle,
  required bool value,
  required ValueChanged<bool> onChanged,
}) {
  return _rowPill(
    s,
    title: title,
    subtitle: subtitle,
    trailing: SizedBox(
      width: 48 * s,
      child: Switch(
        value: value,
        activeThumbColor: kAccent,
        onChanged: onChanged,
      ),
    ),
    onTap: () => onChanged(!value),
  );
}

Widget _actionRow({
  required double s,
  required Widget icon,
  required String title,
  String? subtitle,
  Widget? trailing,
  VoidCallback? onTap,
}) {
  return _rowPill(
    s,
    leading: icon,
    title: title,
    subtitle: subtitle,
    trailing: trailing,
    onTap: onTap,
  );
}

/// 标准选择行：选中态沿用 effects_page _FxChoiceRow 的视觉语言
/// （accent 底 + 边框 + 对勾），未选中回落统一深灰胶囊
class _SettingsChoiceRow extends StatelessWidget {
  const _SettingsChoiceRow({
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    const accent = kAccent;
    return PressableScale(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? accent.withValues(alpha: 0.18) : kSteppedTileBg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: selected ? accent : Colors.transparent),
            ),
            child: SizedBox(
              height: 48 * s,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16 * s),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16 * s,
                          fontWeight: FontWeight.w600,
                          color: selected
                              ? accent
                              : Colors.white.withValues(alpha: 0.9),
                        ),
                      ),
                    ),
                    if (selected)
                      Icon(Icons.check_rounded, size: 17 * s, color: accent),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _pickScanFormats(BuildContext context, AppSettings s) async {
  final sc = context.watchScale();
  final container = ProviderScope.containerOf(context, listen: false);
  final selected = {...s.scanFormats};
  final ok = await showFullDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => FullDialogScaffold(
        title: tr('扫描格式'),
        content: Wrap(
          spacing: 6 * sc,
          runSpacing: 8 * sc,
          alignment: WrapAlignment.center,
          children: [
            for (final f in kSupportedScanFormats)
              FilterChip(
                label: Text(f, style: TextStyle(fontSize: 12 * sc)),
                selected: selected.contains(f),
                onSelected: (v) => setState(() {
                  v ? selected.add(f) : selected.remove(f);
                }),
              ),
          ],
        ),
        actions: [
          FullDialogButton(
            label: tr('取消'),
            onPressed: () => Navigator.pop(context),
          ),
          FullDialogButton(
            label: tr('确定'),
            primary: true,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    ),
  );
  if (ok == true) {
    final next = selected.isEmpty
        ? List<String>.from(kSupportedScanFormats)
        : selected.toList();
    await container.read(settingsProvider.notifier).setScanFormats(next);
  }
}

Future<void> _pickMinDuration(BuildContext context, AppSettings s) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final options = [
    (0, tr('不过滤')),
    (30, tr('30 秒以上')),
    (60, tr('1 分钟以上')),
    (120, tr('2 分钟以上')),
  ];
  final v = await showFullPicker<int>(
    context,
    title: tr('最短时长'),
    current: s.libraryMinDurationSeconds,
    options: options,
  );
  if (v != null) {
    await container
        .read(settingsProvider.notifier)
        .setLibraryMinDurationSeconds(v);
  }
}

/// 1.0 → "1"，1.5 → "1.5"，避免界面上出现多余的 ".0"。
String _formatMb(double value) => value == value.roundToDouble()
    ? value.toInt().toString()
    : value.toStringAsFixed(1);

Future<void> _pickMinFileSize(BuildContext context, AppSettings s) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final options = [
    (0.0, tr('不过滤')),
    (1.0, tr('{n} MB', {'n': 1})),
    (2.0, tr('{n} MB', {'n': 2})),
    (5.0, tr('{n} MB', {'n': 5})),
    (10.0, tr('{n} MB', {'n': 10})),
  ];
  final v = await showFullPicker<double>(
    context,
    title: tr('最小文件大小'),
    current: s.libraryMinFileSizeMb,
    options: options,
  );
  if (v != null) {
    await container.read(settingsProvider.notifier).setLibraryMinFileSizeMb(v);
  }
}
