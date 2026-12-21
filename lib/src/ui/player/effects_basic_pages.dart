part of 'effects_page.dart';

class _EqPage extends ConsumerWidget {
  const _EqPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.watchScale();
    final sfx = ref.watch(soundEffectProvider).settings;
    final mgr = ref.read(soundEffectProvider.notifier);
    return _FxScaffold(
      title: tr('均衡器'),
      children: _dspLocked(context, [
        Wrap(
          spacing: 7 * s,
          runSpacing: 7 * s,
          alignment: WrapAlignment.center,
          children: [
            for (final p in eqPresets)
              _FxChip(
                label: tr(p.name),
                active: listEquals(p.gains, sfx.eqGains),
                onTap: () {
                  unawaited(Haptics.tick());
                  unawaited(mgr.applyEqPreset(p.name));
                },
              ),
          ],
        ),
        SizedBox(height: 12 * s),
        for (var i = 0; i < 10; i++)
          _FxSlider(
            label: '${eqFreqLabels[i]}Hz',
            value: sfx.eqGains[i],
            min: -12,
            max: 12,
            divisions: 24,
            fmt: (v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)} dB',
            onChanged: (v) => mgr.setEqGain(i, v),
          ),
      ]),
    );
  }
}

// ———————————————————————————— 变速变调 ————————————————————————————

class _SpeedPitchPage extends ConsumerWidget {
  const _SpeedPitchPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.watchScale();
    final sfx = ref.watch(soundEffectProvider).settings;
    final mgr = ref.read(soundEffectProvider.notifier);
    return _FxScaffold(
      title: tr('变速变调'),
      children: [
        _FxSlider(
          label: tr('变调'),
          value: sfx.pitchShift,
          min: 50,
          max: 200,
          divisions: 30,
          fmt: (v) => '${v.round()}%',
          onChanged: (v) => mgr.set(sfx.copyWith(pitchShift: v)),
        ),
        _FxSlider(
          label: tr('变速'),
          value: sfx.playbackRate,
          min: 50,
          max: 200,
          divisions: 30,
          fmt: (v) => '${v.round()}%',
          onChanged: (v) => mgr.set(sfx.copyWith(playbackRate: v)),
        ),
        _FxSwitchRow(
          label: tr('变速时保持音调'),
          value: sfx.preservesPitch,
          onChanged: (v) {
            unawaited(Haptics.tick());
            unawaited(mgr.set(sfx.copyWith(preservesPitch: v)));
          },
        ),
        SizedBox(height: 4 * s),
        _hint(
          context,
          tr(kDspPipelineSupported ? '效果经 DSP 引擎实时处理' : '经播放器原生变速/变调处理'),
        ),
      ],
    );
  }
}

// ———————————————————————————— 混响 ————————————————————————————

class _ReverbPage extends ConsumerWidget {
  const _ReverbPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sfx = ref.watch(soundEffectProvider).settings;
    final mgr = ref.read(soundEffectProvider.notifier);
    return _FxScaffold(
      title: tr('混响'),
      children: _dspLocked(context, [
        // 标准阶梯列表形态：一行一个预设，替代圆屏上折行难控的 chip 网格
        _FxChoiceRow(
          label: tr('关闭'),
          active: sfx.reverbKind == 'none',
          onTap: () {
            unawaited(Haptics.tick());
            unawaited(
              mgr.set(
                sfx.copyWith(
                  reverbKind: 'none',
                  reverbPreset: '',
                  reverbDry: 0,
                  reverbWet: 0,
                ),
              ),
            );
          },
        ),
        _FxSectionLabel(tr('卷积采样')),
        for (final p in reverbPresets)
          _FxChoiceRow(
            label: tr(p.label),
            active:
                sfx.reverbKind == 'convolution' && sfx.reverbPreset == p.label,
            onTap: () {
              unawaited(Haptics.tick());
              unawaited(
                mgr.set(
                  sfx.copyWith(
                    reverbKind: 'convolution',
                    reverbPreset: p.label,
                    reverbDry: p.dry / 100,
                    reverbWet: p.wet / 100,
                  ),
                ),
              );
            },
          ),
        _FxSectionLabel(tr('算法合成')),
        for (final p in algoReverbPresets)
          _FxChoiceRow(
            label: tr(p.label),
            active:
                sfx.reverbKind == 'algorithmic' && sfx.reverbPreset == p.label,
            onTap: () {
              unawaited(Haptics.tick());
              unawaited(
                mgr.set(
                  sfx.copyWith(
                    reverbKind: 'algorithmic',
                    reverbPreset: p.label,
                    reverbDry: p.dry / 100,
                    reverbWet: p.wet / 100,
                  ),
                ),
              );
            },
          ),
      ]),
    );
  }
}

// ———————————————————————————— 空间音效 ————————————————————————————

class _SpatialPage extends ConsumerWidget {
  const _SpatialPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sfx = ref.watch(soundEffectProvider).settings;
    final mgr = ref.read(soundEffectProvider.notifier);
    return _FxScaffold(
      title: tr('空间音效'),
      children: _dspLocked(context, [
        // 标准阶梯列表形态：一行一个模式，替代圆屏上折行难控的 chip 网格
        for (final (mode, label) in [
          ('none', tr('关闭')),
          ('surround3d', tr('3D 环绕')),
          ('d8', '8D'),
          ('d36', '36D'),
          ('virtual', tr('虚拟环绕')),
        ])
          _FxChoiceRow(
            label: label,
            active: sfx.spatialMode == mode,
            onTap: () {
              unawaited(Haptics.tick());
              unawaited(mgr.set(sfx.copyWith(spatialMode: mode)));
            },
          ),
        if (sfx.spatialMode == 'virtual') ...[
          _FxSectionLabel(tr('声道布局')),
          _FxChoiceRow(
            label: tr('5.1 声道'),
            active: sfx.virtualSurroundMode == '5.1',
            onTap: () {
              unawaited(Haptics.tick());
              unawaited(mgr.set(sfx.copyWith(virtualSurroundMode: '5.1')));
            },
          ),
          _FxChoiceRow(
            label: tr('7.1 声道'),
            active: sfx.virtualSurroundMode == '7.1',
            onTap: () {
              unawaited(Haptics.tick());
              unawaited(mgr.set(sfx.copyWith(virtualSurroundMode: '7.1')));
            },
          ),
        ],
      ]),
    );
  }
}

// ———————————————————————————— 高级音效（19 项，数据驱动） ————————————————————————————
