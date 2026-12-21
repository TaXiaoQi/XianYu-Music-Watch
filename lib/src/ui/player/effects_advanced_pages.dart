part of 'effects_page.dart';

class _AdvancedPage extends ConsumerWidget {
  const _AdvancedPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sfx = ref.watch(soundEffectProvider).settings;
    final mgr = ref.read(soundEffectProvider.notifier);
    return _FxScaffold(
      title: tr('高级音效'),
      children: _dspLocked(context, [
        for (final spec in _kAdvancedFx)
          _AdvRow(
            spec: spec,
            enabled: spec.enabled(sfx),
            onToggle: (v) {
              unawaited(Haptics.tick());
              unawaited(mgr.set(spec.toggle(sfx)));
            },
            onTap: spec.hasDetail
                ? () => showFullDialog(
                    context: context,
                    builder: (_) => _FxConfigPage(spec: spec),
                  )
                : () {
                    unawaited(Haptics.tick());
                    unawaited(mgr.set(spec.toggle(sfx)));
                  },
          ),
      ]),
    );
  }
}

class _AdvRow extends StatelessWidget {
  const _AdvRow({
    required this.spec,
    required this.enabled,
    required this.onToggle,
    required this.onTap,
  });

  final _FxSpec spec;
  final bool enabled;
  final ValueChanged<bool> onToggle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    return Padding(
      padding: EdgeInsets.only(bottom: 8 * s),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 3 * s),
        decoration: BoxDecoration(
          color: enabled
              ? Colors.white.withValues(alpha: 0.09)
              : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(22 * s),
          border: Border.all(
            color: enabled
                ? _accent.withValues(alpha: 0.35)
                : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: PressableScale(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          tr(spec.label),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5 * s,
                            fontWeight: FontWeight.w600,
                            color: enabled
                                ? Colors.white.withValues(alpha: 0.92)
                                : Colors.white.withValues(alpha: 0.35),
                          ),
                        ),
                      ),
                      if (spec.hasDetail) ...[
                        SizedBox(width: 5 * s),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 15 * s,
                          color: Colors.white.withValues(alpha: 0.35),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 44 * s,
              child: Switch(
                value: enabled,
                activeThumbColor: _accent,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: onToggle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FxConfigPage extends ConsumerWidget {
  const _FxConfigPage({required this.spec});

  final _FxSpec spec;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.watchScale();
    final sfx = ref.watch(soundEffectProvider).settings;
    final mgr = ref.read(soundEffectProvider.notifier);
    return _FxScaffold(
      title: tr(spec.label),
      children: _dspLocked(context, [
        _FxSwitchRow(
          label: tr('启用'),
          value: spec.enabled(sfx),
          onChanged: (v) {
            unawaited(Haptics.tick());
            unawaited(mgr.set(spec.toggle(sfx)));
          },
        ),
        for (final flag in spec.flags)
          _FxSwitchRow(
            label: tr(flag.label),
            value: flag.get(sfx),
            onChanged: (v) {
              unawaited(Haptics.tick());
              unawaited(mgr.set(flag.set(sfx, v)));
            },
          ),
        for (final choice in spec.choices) ...[
          Text(
            tr(choice.label),
            style: TextStyle(
              fontSize: 10.5 * s,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.45),
            ),
          ),
          SizedBox(height: 6 * s),
          Wrap(
            spacing: 7 * s,
            runSpacing: 7 * s,
            alignment: WrapAlignment.center,
            children: [
              for (final (value, label) in choice.options)
                _FxChip(
                  label: tr(label),
                  active: choice.get(sfx) == value,
                  onTap: () {
                    unawaited(Haptics.tick());
                    unawaited(mgr.set(choice.set(sfx, value)));
                  },
                ),
            ],
          ),
          SizedBox(height: 10 * s),
        ],
        for (final param in spec.params)
          _FxSlider(
            label: tr(param.label),
            value: param.get(sfx),
            min: param.min,
            max: param.max,
            divisions: param.divisions,
            fmt: param.fmt,
            onChanged: (v) => mgr.set(param.set(sfx, v)),
          ),
      ]),
    );
  }
}

// ———————————————————————————— 通用部件 ————————————————————————————
