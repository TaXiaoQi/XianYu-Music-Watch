import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/haptics.dart';
import '../../core/watch_fit.dart';
import '../../effects/sound_effect_provider.dart';
import '../../i18n/i18n.dart';
import '../common/full_dialog.dart';
import '../common/press_scale.dart';
import '../common/stepped_list.dart';
import '../common/theme_colors.dart';

part 'effects_advanced_model.dart';
part 'effects_advanced_pages.dart';
part 'effects_basic_pages.dart';
part 'effects_common_widgets.dart';

void openSoundEffectsPage(BuildContext context) {
  unawaited(
    showFullDialog(context: context, builder: (_) => const _EffectsHomePage()),
  );
}

const Color _accent = kAccent;

// ———————————————————————————— 主页（五分组菜单） ————————————————————————————

class _EffectsHomePage extends ConsumerWidget {
  const _EffectsHomePage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.watchScale();
    final sfx = ref.watch(soundEffectProvider).settings;
    final dsp = kDspPipelineSupported;
    return _FxScaffold(
      title: tr('音效'),
      actions: [
        FullDialogButton(
          label: tr('重置全部音效'),
          onPressed: () async {
            final ok = await showFullConfirm(
              context,
              title: tr('重置全部音效？'),
              okLabel: tr('重置'),
            );
            if (ok == true && context.mounted) {
              await Haptics.tick();
              await ref.read(soundEffectProvider.notifier).resetAll();
            }
          },
        ),
      ],
      children: [
        if (!dsp) ...[
          _hint(context, tr('当前系统不支持 DSP 音效，仅变速变调可用')),
          SizedBox(height: 10 * s),
        ],
        _FxRow(
          icon: Icons.equalizer_rounded,
          label: tr('均衡器'),
          value: _eqValue(sfx),
          enabled: dsp,
          onTap: () =>
              showFullDialog(context: context, builder: (_) => const _EqPage()),
        ),
        _FxRow(
          icon: Icons.speed_rounded,
          label: tr('变速变调'),
          value: _speedPitchValue(sfx),
          enabled: true,
          onTap: () => showFullDialog(
            context: context,
            builder: (_) => const _SpeedPitchPage(),
          ),
        ),
        _FxRow(
          icon: Icons.graphic_eq_rounded,
          label: tr('混响'),
          value: _reverbValue(sfx),
          enabled: dsp,
          onTap: () => showFullDialog(
            context: context,
            builder: (_) => const _ReverbPage(),
          ),
        ),
        _FxRow(
          icon: Icons.surround_sound_rounded,
          label: tr('空间音效'),
          value: _spatialValue(sfx),
          enabled: dsp,
          onTap: () => showFullDialog(
            context: context,
            builder: (_) => const _SpatialPage(),
          ),
        ),
        _FxRow(
          icon: Icons.tune_rounded,
          label: tr('高级音效'),
          value: _advancedValue(sfx),
          enabled: dsp,
          onTap: () => showFullDialog(
            context: context,
            builder: (_) => const _AdvancedPage(),
          ),
        ),
      ],
    );
  }

  String _eqValue(SoundEffectSettings s) {
    for (final p in eqPresets) {
      if (listEquals(p.gains, s.eqGains)) return tr(p.name);
    }
    if (s.eqGains.any((g) => g != 0)) return tr('自定义');
    return tr('关闭');
  }

  String _speedPitchValue(SoundEffectSettings s) =>
      (s.playbackRate - 100).abs() < 0.5 && (s.pitchShift - 100).abs() < 0.5
      ? tr('默认')
      : '${s.playbackRate.round()}% · ${s.pitchShift.round()}%';

  String _reverbValue(SoundEffectSettings s) {
    if (s.reverbKind == 'none') return tr('关闭');
    for (final p in [...reverbPresets, ...algoReverbPresets]) {
      if (p.label == s.reverbPreset) return tr(p.label);
    }
    return tr('开启');
  }

  String _spatialValue(SoundEffectSettings s) => switch (s.spatialMode) {
    'surround3d' => tr('3D 环绕'),
    'd8' => '8D',
    'd36' => '36D',
    'virtual' => tr('虚拟环绕 {m}', {'m': s.virtualSurroundMode}),
    _ => tr('关闭'),
  };

  String _advancedValue(SoundEffectSettings s) {
    final n = _kAdvancedFx.where((f) => f.enabled(s)).length;
    return n == 0 ? tr('关闭') : tr('{n} 项开启', {'n': n});
  }
}

// ———————————————————————————— 均衡器 ————————————————————————————
