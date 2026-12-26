part of 'effects_page.dart';

class _FxParam {
  final String label;
  final double min;
  final double max;
  final int divisions;
  final String Function(double) fmt;
  final double Function(SoundEffectSettings) get;
  final SoundEffectSettings Function(SoundEffectSettings, double) set;
  const _FxParam(
    this.label,
    this.min,
    this.max,
    this.divisions,
    this.fmt,
    this.get,
    this.set,
  );
}

class _FxChoice {
  final String label;
  final List<(String, String)> options;
  final String Function(SoundEffectSettings) get;
  final SoundEffectSettings Function(SoundEffectSettings, String) set;
  const _FxChoice(this.label, this.options, this.get, this.set);
}

class _FxFlag {
  final String label;
  final bool Function(SoundEffectSettings) get;
  final SoundEffectSettings Function(SoundEffectSettings, bool) set;
  const _FxFlag(this.label, this.get, this.set);
}

class _FxSpec {
  final String label;
  final bool Function(SoundEffectSettings) enabled;
  final SoundEffectSettings Function(SoundEffectSettings) toggle;
  final List<_FxFlag> flags;
  final List<_FxChoice> choices;
  final List<_FxParam> params;
  const _FxSpec(
    this.label, {
    required this.enabled,
    required this.toggle,
    this.flags = const [],
    this.choices = const [],
    this.params = const [],
  });

  bool get hasDetail =>
      flags.isNotEmpty || choices.isNotEmpty || params.isNotEmpty;
}

final List<_FxSpec> _kAdvancedFx = [
  _FxSpec(
    '消人声',
    enabled: (s) => s.vocalRemoval,
    toggle: (s) => s.copyWith(vocalRemoval: !s.vocalRemoval),
  ),
  _FxSpec(
    '颤音',
    enabled: (s) => s.vibratoEnabled,
    toggle: (s) => s.copyWith(vibratoEnabled: !s.vibratoEnabled),
    params: [
      _FxParam(
        '速率',
        0.5,
        10,
        38,
        _fmtHz2,
        (s) => s.vibratoRate,
        (s, v) => s.copyWith(vibratoRate: v),
      ),
      _FxParam(
        '深度',
        0,
        100,
        100,
        _fmtPct,
        (s) => s.vibratoDepth,
        (s, v) => s.copyWith(vibratoDepth: v),
      ),
    ],
  ),
  _FxSpec(
    '抖音',
    enabled: (s) => s.tremoloEnabled,
    toggle: (s) => s.copyWith(tremoloEnabled: !s.tremoloEnabled),
    params: [
      _FxParam(
        '速率',
        0.5,
        10,
        38,
        _fmtHz2,
        (s) => s.tremoloRate,
        (s, v) => s.copyWith(tremoloRate: v),
      ),
      _FxParam(
        '深度',
        0,
        100,
        100,
        _fmtPct,
        (s) => s.tremoloDepth,
        (s, v) => s.copyWith(tremoloDepth: v),
      ),
    ],
  ),
  _FxSpec(
    'Bass 增强',
    enabled: (s) => s.bassBoostEnabled,
    toggle: (s) => s.copyWith(bassBoostEnabled: !s.bassBoostEnabled),
    flags: [
      _FxFlag(
        '动态回弹',
        (s) => s.bassBoostDynamic,
        (s, v) => s.copyWith(bassBoostDynamic: v),
      ),
    ],
    params: [
      _FxParam(
        '增益',
        0,
        15,
        30,
        _fmtDb1,
        (s) => s.bassBoostGain,
        (s, v) => s.copyWith(bassBoostGain: v),
      ),
    ],
  ),
  _FxSpec(
    '高音增强',
    enabled: (s) => s.trebleEnabled,
    toggle: (s) => s.copyWith(trebleEnabled: !s.trebleEnabled),
    params: [
      _FxParam(
        '增益',
        0,
        15,
        30,
        _fmtDb1,
        (s) => s.trebleGain,
        (s, v) => s.copyWith(trebleGain: v),
      ),
    ],
  ),
  _FxSpec(
    '失真',
    enabled: (s) => s.distortionEnabled,
    toggle: (s) => s.copyWith(distortionEnabled: !s.distortionEnabled),
    choices: [
      _FxChoice(
        '类型',
        [('soft', '软失真'), ('hard', '硬失真')],
        (s) => s.distortionType,
        (s, v) => s.copyWith(distortionType: v),
      ),
    ],
    params: [
      _FxParam(
        '程度',
        0,
        100,
        100,
        _fmtPct,
        (s) => s.distortionAmount,
        (s, v) => s.copyWith(distortionAmount: v),
      ),
    ],
  ),
  _FxSpec(
    '延迟回声',
    enabled: (s) => s.delayEnabled,
    toggle: (s) => s.copyWith(delayEnabled: !s.delayEnabled),
    choices: [
      _FxChoice(
        '类型',
        [('single', '单声道'), ('pingpong', '双声道')],
        (s) => s.delayType,
        (s, v) => s.copyWith(delayType: v),
      ),
    ],
    params: [
      _FxParam(
        '时间',
        10,
        1000,
        99,
        _fmtMs,
        (s) => s.delayTime,
        (s, v) => s.copyWith(delayTime: v),
      ),
      _FxParam(
        '反馈',
        0,
        100,
        100,
        _fmtPct,
        (s) => s.delayFeedback,
        (s, v) => s.copyWith(delayFeedback: v),
      ),
      _FxParam(
        '混合',
        0,
        100,
        100,
        _fmtPct,
        (s) => s.delayMix,
        (s, v) => s.copyWith(delayMix: v),
      ),
    ],
  ),
  _FxSpec(
    '镶边',
    enabled: (s) => s.flangerEnabled,
    toggle: (s) => s.copyWith(flangerEnabled: !s.flangerEnabled),
    params: [
      _FxParam(
        '速率',
        0.1,
        5,
        49,
        _fmtHz2,
        (s) => s.flangerRate,
        (s, v) => s.copyWith(flangerRate: v),
      ),
      _FxParam(
        '深度',
        0,
        20,
        20,
        _fmt1,
        (s) => s.flangerDepth,
        (s, v) => s.copyWith(flangerDepth: v),
      ),
      _FxParam(
        '反馈',
        0,
        90,
        90,
        _fmtPct,
        (s) => s.flangerFeedback,
        (s, v) => s.copyWith(flangerFeedback: v),
      ),
      _FxParam(
        '混合',
        0,
        100,
        100,
        _fmtPct,
        (s) => s.flangerMix,
        (s, v) => s.copyWith(flangerMix: v),
      ),
    ],
  ),
  _FxSpec(
    '相位',
    enabled: (s) => s.phaserEnabled,
    toggle: (s) => s.copyWith(phaserEnabled: !s.phaserEnabled),
    params: [
      _FxParam(
        '速率',
        0.1,
        5,
        49,
        _fmtHz2,
        (s) => s.phaserRate,
        (s, v) => s.copyWith(phaserRate: v),
      ),
      _FxParam(
        '深度',
        0,
        20,
        20,
        _fmt1,
        (s) => s.phaserDepth,
        (s, v) => s.copyWith(phaserDepth: v),
      ),
      _FxParam(
        '反馈',
        0,
        90,
        90,
        _fmtPct,
        (s) => s.phaserFeedback,
        (s, v) => s.copyWith(phaserFeedback: v),
      ),
      _FxParam(
        '混合',
        0,
        100,
        100,
        _fmtPct,
        (s) => s.phaserMix,
        (s, v) => s.copyWith(phaserMix: v),
      ),
    ],
  ),
  _FxSpec(
    '压缩器',
    enabled: (s) => s.compressorEnabled,
    toggle: (s) => s.copyWith(compressorEnabled: !s.compressorEnabled),
    params: [
      _FxParam(
        '阈值',
        -60,
        0,
        60,
        _fmtDb0,
        (s) => s.compressorThreshold,
        (s, v) => s.copyWith(compressorThreshold: v),
      ),
      _FxParam(
        '比率',
        1,
        20,
        19,
        _fmtRatio,
        (s) => s.compressorRatio,
        (s, v) => s.copyWith(compressorRatio: v),
      ),
      _FxParam(
        '起音',
        0,
        100,
        100,
        _fmtMs,
        (s) => s.compressorAttack,
        (s, v) => s.copyWith(compressorAttack: v),
      ),
      _FxParam(
        '释放',
        10,
        1000,
        99,
        _fmtMs,
        (s) => s.compressorRelease,
        (s, v) => s.copyWith(compressorRelease: v),
      ),
    ],
  ),
  _FxSpec(
    '噪声门',
    enabled: (s) => s.noiseGateEnabled,
    toggle: (s) => s.copyWith(noiseGateEnabled: !s.noiseGateEnabled),
    params: [
      _FxParam(
        '阈值',
        -90,
        0,
        90,
        _fmtDb0,
        (s) => s.noiseGateThreshold,
        (s, v) => s.copyWith(noiseGateThreshold: v),
      ),
    ],
  ),
  _FxSpec(
    '限制器',
    enabled: (s) => s.limiterEnabled,
    toggle: (s) => s.copyWith(limiterEnabled: !s.limiterEnabled),
    params: [
      _FxParam(
        '阈值',
        -12,
        0,
        12,
        _fmtDb0,
        (s) => s.limiterThreshold,
        (s, v) => s.copyWith(limiterThreshold: v),
      ),
    ],
  ),
  _FxSpec(
    '谐波激励器',
    enabled: (s) => s.exciterEnabled,
    toggle: (s) => s.copyWith(exciterEnabled: !s.exciterEnabled),
    params: [
      _FxParam(
        '强度',
        0,
        100,
        100,
        _fmtPct,
        (s) => s.exciterAmount,
        (s, v) => s.copyWith(exciterAmount: v),
      ),
      _FxParam(
        '频率',
        1000,
        8000,
        70,
        _fmtHz0,
        (s) => s.exciterFrequency,
        (s, v) => s.copyWith(exciterFrequency: v),
      ),
    ],
  ),
  _FxSpec(
    '次谐波低音',
    enabled: (s) => s.subBassEnabled,
    toggle: (s) => s.copyWith(subBassEnabled: !s.subBassEnabled),
    params: [
      _FxParam(
        '强度',
        0,
        100,
        100,
        _fmtPct,
        (s) => s.subBassAmount,
        (s, v) => s.copyWith(subBassAmount: v),
      ),
      _FxParam(
        '频率',
        40,
        200,
        32,
        _fmtHz0,
        (s) => s.subBassFrequency,
        (s, v) => s.copyWith(subBassFrequency: v),
      ),
    ],
  ),
  _FxSpec(
    'Lo-Fi',
    enabled: (s) => s.loFiEnabled,
    toggle: (s) => s.copyWith(loFiEnabled: !s.loFiEnabled),
    params: [
      _FxParam(
        '采样率',
        2000,
        22050,
        25,
        _fmtHz0,
        (s) => s.loFiSampleRate,
        (s, v) => s.copyWith(loFiSampleRate: v),
      ),
      _FxParam(
        '位深',
        4,
        16,
        12,
        _fmtBit,
        (s) => s.loFiBitDepth,
        (s, v) => s.copyWith(loFiBitDepth: v),
      ),
    ],
  ),
  _FxSpec(
    '立体声拓宽',
    enabled: (s) => s.stereoWidenEnabled,
    toggle: (s) => s.copyWith(stereoWidenEnabled: !s.stereoWidenEnabled),
    params: [
      _FxParam(
        '宽度',
        0,
        3,
        20,
        _fmtX2,
        (s) => s.stereoWidenAmount,
        (s, v) => s.copyWith(stereoWidenAmount: v),
      ),
    ],
  ),
  _FxSpec(
    '单声道合并',
    enabled: (s) => s.monoMerge,
    toggle: (s) => s.copyWith(monoMerge: !s.monoMerge),
  ),
  _FxSpec(
    '左右交换',
    enabled: (s) => s.channelSwap,
    toggle: (s) => s.copyWith(channelSwap: !s.channelSwap),
  ),
  _FxSpec(
    'V4A 增强',
    enabled: (s) => s.v4aEnabled,
    toggle: (s) => s.copyWith(v4aEnabled: !s.v4aEnabled),
  ),
];

String _fmtPct(double v) => '${v.round()}%';
String _fmtHz0(double v) => '${v.round()} Hz';
String _fmtHz2(double v) => '${v.toStringAsFixed(2)} Hz';
String _fmtDb0(double v) => '${v.round()} dB';
String _fmtDb1(double v) => '+${v.toStringAsFixed(1)} dB';
String _fmtMs(double v) => '${v.round()} ms';
String _fmtBit(double v) => '${v.round()} bit';
String _fmtRatio(double v) => '${v.toStringAsFixed(1)} : 1';
String _fmt1(double v) => v.toStringAsFixed(1);
String _fmtX2(double v) => '${v.toStringAsFixed(2)}x';
