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
    this.label, {
    required this.min,
    required this.max,
    required this.divisions,
    required this.fmt,
    required this.get,
    required this.set,
  });
}

class _FxChoice {
  final String label;
  final List<(String, String)> options;
  final String Function(SoundEffectSettings) get;
  final SoundEffectSettings Function(SoundEffectSettings, String) set;
  const _FxChoice(
    this.label, {
    required this.options,
    required this.get,
    required this.set,
  });
}

class _FxFlag {
  final String label;
  final bool Function(SoundEffectSettings) get;
  final SoundEffectSettings Function(SoundEffectSettings, bool) set;
  const _FxFlag(this.label, {required this.get, required this.set});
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

const List<_FxSpec> _kAdvancedFx = [
  _FxSpec('消人声', enabled: _enVocalRemoval, toggle: _tgVocalRemoval),
  _FxSpec(
    '颤音',
    enabled: _enVibrato,
    toggle: _tgVibrato,
    params: [
      _FxParam(
        '速率',
        min: 0.5,
        max: 10,
        divisions: 38,
        fmt: _fmtHz2,
        get: _getVibratoRate,
        set: _setVibratoRate,
      ),
      _FxParam(
        '深度',
        min: 0,
        max: 100,
        divisions: 100,
        fmt: _fmtPct,
        get: _getVibratoDepth,
        set: _setVibratoDepth,
      ),
    ],
  ),
  _FxSpec(
    '抖音',
    enabled: _enTremolo,
    toggle: _tgTremolo,
    params: [
      _FxParam(
        '速率',
        min: 0.5,
        max: 10,
        divisions: 38,
        fmt: _fmtHz2,
        get: _getTremoloRate,
        set: _setTremoloRate,
      ),
      _FxParam(
        '深度',
        min: 0,
        max: 100,
        divisions: 100,
        fmt: _fmtPct,
        get: _getTremoloDepth,
        set: _setTremoloDepth,
      ),
    ],
  ),
  _FxSpec(
    'Bass 增强',
    enabled: _enBassBoost,
    toggle: _tgBassBoost,
    flags: [_FxFlag('动态回弹', get: _getBassDynamic, set: _setBassDynamic)],
    params: [
      _FxParam(
        '增益',
        min: 0,
        max: 15,
        divisions: 30,
        fmt: _fmtDb1,
        get: _getBassGain,
        set: _setBassGain,
      ),
    ],
  ),
  _FxSpec(
    '高音增强',
    enabled: _enTreble,
    toggle: _tgTreble,
    params: [
      _FxParam(
        '增益',
        min: 0,
        max: 15,
        divisions: 30,
        fmt: _fmtDb1,
        get: _getTrebleGain,
        set: _setTrebleGain,
      ),
    ],
  ),
  _FxSpec(
    '失真',
    enabled: _enDistortion,
    toggle: _tgDistortion,
    choices: [
      _FxChoice(
        '类型',
        options: [('soft', '软失真'), ('hard', '硬失真')],
        get: _getDistortionType,
        set: _setDistortionType,
      ),
    ],
    params: [
      _FxParam(
        '程度',
        min: 0,
        max: 100,
        divisions: 100,
        fmt: _fmtPct,
        get: _getDistortionAmount,
        set: _setDistortionAmount,
      ),
    ],
  ),
  _FxSpec(
    '延迟回声',
    enabled: _enDelay,
    toggle: _tgDelay,
    choices: [
      _FxChoice(
        '类型',
        options: [('single', '单声道'), ('pingpong', '双声道')],
        get: _getDelayType,
        set: _setDelayType,
      ),
    ],
    params: [
      _FxParam(
        '时间',
        min: 10,
        max: 1000,
        divisions: 99,
        fmt: _fmtMs,
        get: _getDelayTime,
        set: _setDelayTime,
      ),
      _FxParam(
        '反馈',
        min: 0,
        max: 100,
        divisions: 100,
        fmt: _fmtPct,
        get: _getDelayFeedback,
        set: _setDelayFeedback,
      ),
      _FxParam(
        '混合',
        min: 0,
        max: 100,
        divisions: 100,
        fmt: _fmtPct,
        get: _getDelayMix,
        set: _setDelayMix,
      ),
    ],
  ),
  _FxSpec(
    '镶边',
    enabled: _enFlanger,
    toggle: _tgFlanger,
    params: [
      _FxParam(
        '速率',
        min: 0.1,
        max: 5,
        divisions: 49,
        fmt: _fmtHz2,
        get: _getFlangerRate,
        set: _setFlangerRate,
      ),
      _FxParam(
        '深度',
        min: 0,
        max: 20,
        divisions: 20,
        fmt: _fmt1,
        get: _getFlangerDepth,
        set: _setFlangerDepth,
      ),
      _FxParam(
        '反馈',
        min: 0,
        max: 90,
        divisions: 90,
        fmt: _fmtPct,
        get: _getFlangerFeedback,
        set: _setFlangerFeedback,
      ),
      _FxParam(
        '混合',
        min: 0,
        max: 100,
        divisions: 100,
        fmt: _fmtPct,
        get: _getFlangerMix,
        set: _setFlangerMix,
      ),
    ],
  ),
  _FxSpec(
    '相位',
    enabled: _enPhaser,
    toggle: _tgPhaser,
    params: [
      _FxParam(
        '速率',
        min: 0.1,
        max: 5,
        divisions: 49,
        fmt: _fmtHz2,
        get: _getPhaserRate,
        set: _setPhaserRate,
      ),
      _FxParam(
        '深度',
        min: 0,
        max: 20,
        divisions: 20,
        fmt: _fmt1,
        get: _getPhaserDepth,
        set: _setPhaserDepth,
      ),
      _FxParam(
        '反馈',
        min: 0,
        max: 90,
        divisions: 90,
        fmt: _fmtPct,
        get: _getPhaserFeedback,
        set: _setPhaserFeedback,
      ),
      _FxParam(
        '混合',
        min: 0,
        max: 100,
        divisions: 100,
        fmt: _fmtPct,
        get: _getPhaserMix,
        set: _setPhaserMix,
      ),
    ],
  ),
  _FxSpec(
    '压缩器',
    enabled: _enCompressor,
    toggle: _tgCompressor,
    params: [
      _FxParam(
        '阈值',
        min: -60,
        max: 0,
        divisions: 60,
        fmt: _fmtDb0,
        get: _getCompThreshold,
        set: _setCompThreshold,
      ),
      _FxParam(
        '比率',
        min: 1,
        max: 20,
        divisions: 19,
        fmt: _fmtRatio,
        get: _getCompRatio,
        set: _setCompRatio,
      ),
      _FxParam(
        '起音',
        min: 0,
        max: 100,
        divisions: 100,
        fmt: _fmtMs,
        get: _getCompAttack,
        set: _setCompAttack,
      ),
      _FxParam(
        '释放',
        min: 10,
        max: 1000,
        divisions: 99,
        fmt: _fmtMs,
        get: _getCompRelease,
        set: _setCompRelease,
      ),
    ],
  ),
  _FxSpec(
    '噪声门',
    enabled: _enNoiseGate,
    toggle: _tgNoiseGate,
    params: [
      _FxParam(
        '阈值',
        min: -90,
        max: 0,
        divisions: 90,
        fmt: _fmtDb0,
        get: _getNoiseGateThreshold,
        set: _setNoiseGateThreshold,
      ),
    ],
  ),
  _FxSpec(
    '限制器',
    enabled: _enLimiter,
    toggle: _tgLimiter,
    params: [
      _FxParam(
        '阈值',
        min: -12,
        max: 0,
        divisions: 12,
        fmt: _fmtDb0,
        get: _getLimiterThreshold,
        set: _setLimiterThreshold,
      ),
    ],
  ),
  _FxSpec(
    '谐波激励器',
    enabled: _enExciter,
    toggle: _tgExciter,
    params: [
      _FxParam(
        '强度',
        min: 0,
        max: 100,
        divisions: 100,
        fmt: _fmtPct,
        get: _getExciterAmount,
        set: _setExciterAmount,
      ),
      _FxParam(
        '频率',
        min: 1000,
        max: 8000,
        divisions: 70,
        fmt: _fmtHz0,
        get: _getExciterFreq,
        set: _setExciterFreq,
      ),
    ],
  ),
  _FxSpec(
    '次谐波低音',
    enabled: _enSubBass,
    toggle: _tgSubBass,
    params: [
      _FxParam(
        '强度',
        min: 0,
        max: 100,
        divisions: 100,
        fmt: _fmtPct,
        get: _getSubBassAmount,
        set: _setSubBassAmount,
      ),
      _FxParam(
        '频率',
        min: 40,
        max: 200,
        divisions: 32,
        fmt: _fmtHz0,
        get: _getSubBassFreq,
        set: _setSubBassFreq,
      ),
    ],
  ),
  _FxSpec(
    'Lo-Fi',
    enabled: _enLoFi,
    toggle: _tgLoFi,
    params: [
      _FxParam(
        '采样率',
        min: 2000,
        max: 22050,
        divisions: 25,
        fmt: _fmtHz0,
        get: _getLoFiRate,
        set: _setLoFiRate,
      ),
      _FxParam(
        '位深',
        min: 4,
        max: 16,
        divisions: 12,
        fmt: _fmtBit,
        get: _getLoFiBit,
        set: _setLoFiBit,
      ),
    ],
  ),
  _FxSpec(
    '立体声拓宽',
    enabled: _enStereoWiden,
    toggle: _tgStereoWiden,
    params: [
      _FxParam(
        '宽度',
        min: 0,
        max: 3,
        divisions: 20,
        fmt: _fmtX2,
        get: _getStereoWiden,
        set: _setStereoWiden,
      ),
    ],
  ),
  _FxSpec('单声道合并', enabled: _enMonoMerge, toggle: _tgMonoMerge),
  _FxSpec('左右交换', enabled: _enChannelSwap, toggle: _tgChannelSwap),
  _FxSpec('V4A 增强', enabled: _enV4a, toggle: _tgV4a),
];

bool _enVocalRemoval(SoundEffectSettings s) => s.vocalRemoval;
SoundEffectSettings _tgVocalRemoval(SoundEffectSettings s) =>
    s.copyWith(vocalRemoval: !s.vocalRemoval);
bool _enVibrato(SoundEffectSettings s) => s.vibratoEnabled;
SoundEffectSettings _tgVibrato(SoundEffectSettings s) =>
    s.copyWith(vibratoEnabled: !s.vibratoEnabled);
double _getVibratoRate(SoundEffectSettings s) => s.vibratoRate;
SoundEffectSettings _setVibratoRate(SoundEffectSettings s, double v) =>
    s.copyWith(vibratoRate: v);
double _getVibratoDepth(SoundEffectSettings s) => s.vibratoDepth;
SoundEffectSettings _setVibratoDepth(SoundEffectSettings s, double v) =>
    s.copyWith(vibratoDepth: v);
bool _enTremolo(SoundEffectSettings s) => s.tremoloEnabled;
SoundEffectSettings _tgTremolo(SoundEffectSettings s) =>
    s.copyWith(tremoloEnabled: !s.tremoloEnabled);
double _getTremoloRate(SoundEffectSettings s) => s.tremoloRate;
SoundEffectSettings _setTremoloRate(SoundEffectSettings s, double v) =>
    s.copyWith(tremoloRate: v);
double _getTremoloDepth(SoundEffectSettings s) => s.tremoloDepth;
SoundEffectSettings _setTremoloDepth(SoundEffectSettings s, double v) =>
    s.copyWith(tremoloDepth: v);
bool _enBassBoost(SoundEffectSettings s) => s.bassBoostEnabled;
SoundEffectSettings _tgBassBoost(SoundEffectSettings s) =>
    s.copyWith(bassBoostEnabled: !s.bassBoostEnabled);
bool _getBassDynamic(SoundEffectSettings s) => s.bassBoostDynamic;
SoundEffectSettings _setBassDynamic(SoundEffectSettings s, bool v) =>
    s.copyWith(bassBoostDynamic: v);
double _getBassGain(SoundEffectSettings s) => s.bassBoostGain;
SoundEffectSettings _setBassGain(SoundEffectSettings s, double v) =>
    s.copyWith(bassBoostGain: v);
bool _enTreble(SoundEffectSettings s) => s.trebleEnabled;
SoundEffectSettings _tgTreble(SoundEffectSettings s) =>
    s.copyWith(trebleEnabled: !s.trebleEnabled);
double _getTrebleGain(SoundEffectSettings s) => s.trebleGain;
SoundEffectSettings _setTrebleGain(SoundEffectSettings s, double v) =>
    s.copyWith(trebleGain: v);
bool _enDistortion(SoundEffectSettings s) => s.distortionEnabled;
SoundEffectSettings _tgDistortion(SoundEffectSettings s) =>
    s.copyWith(distortionEnabled: !s.distortionEnabled);
String _getDistortionType(SoundEffectSettings s) => s.distortionType;
SoundEffectSettings _setDistortionType(SoundEffectSettings s, String v) =>
    s.copyWith(distortionType: v);
double _getDistortionAmount(SoundEffectSettings s) => s.distortionAmount;
SoundEffectSettings _setDistortionAmount(SoundEffectSettings s, double v) =>
    s.copyWith(distortionAmount: v);
bool _enDelay(SoundEffectSettings s) => s.delayEnabled;
SoundEffectSettings _tgDelay(SoundEffectSettings s) =>
    s.copyWith(delayEnabled: !s.delayEnabled);
String _getDelayType(SoundEffectSettings s) => s.delayType;
SoundEffectSettings _setDelayType(SoundEffectSettings s, String v) =>
    s.copyWith(delayType: v);
double _getDelayTime(SoundEffectSettings s) => s.delayTime;
SoundEffectSettings _setDelayTime(SoundEffectSettings s, double v) =>
    s.copyWith(delayTime: v);
double _getDelayFeedback(SoundEffectSettings s) => s.delayFeedback;
SoundEffectSettings _setDelayFeedback(SoundEffectSettings s, double v) =>
    s.copyWith(delayFeedback: v);
double _getDelayMix(SoundEffectSettings s) => s.delayMix;
SoundEffectSettings _setDelayMix(SoundEffectSettings s, double v) =>
    s.copyWith(delayMix: v);
bool _enFlanger(SoundEffectSettings s) => s.flangerEnabled;
SoundEffectSettings _tgFlanger(SoundEffectSettings s) =>
    s.copyWith(flangerEnabled: !s.flangerEnabled);
double _getFlangerRate(SoundEffectSettings s) => s.flangerRate;
SoundEffectSettings _setFlangerRate(SoundEffectSettings s, double v) =>
    s.copyWith(flangerRate: v);
double _getFlangerDepth(SoundEffectSettings s) => s.flangerDepth;
SoundEffectSettings _setFlangerDepth(SoundEffectSettings s, double v) =>
    s.copyWith(flangerDepth: v);
double _getFlangerFeedback(SoundEffectSettings s) => s.flangerFeedback;
SoundEffectSettings _setFlangerFeedback(SoundEffectSettings s, double v) =>
    s.copyWith(flangerFeedback: v);
double _getFlangerMix(SoundEffectSettings s) => s.flangerMix;
SoundEffectSettings _setFlangerMix(SoundEffectSettings s, double v) =>
    s.copyWith(flangerMix: v);
bool _enPhaser(SoundEffectSettings s) => s.phaserEnabled;
SoundEffectSettings _tgPhaser(SoundEffectSettings s) =>
    s.copyWith(phaserEnabled: !s.phaserEnabled);
double _getPhaserRate(SoundEffectSettings s) => s.phaserRate;
SoundEffectSettings _setPhaserRate(SoundEffectSettings s, double v) =>
    s.copyWith(phaserRate: v);
double _getPhaserDepth(SoundEffectSettings s) => s.phaserDepth;
SoundEffectSettings _setPhaserDepth(SoundEffectSettings s, double v) =>
    s.copyWith(phaserDepth: v);
double _getPhaserFeedback(SoundEffectSettings s) => s.phaserFeedback;
SoundEffectSettings _setPhaserFeedback(SoundEffectSettings s, double v) =>
    s.copyWith(phaserFeedback: v);
double _getPhaserMix(SoundEffectSettings s) => s.phaserMix;
SoundEffectSettings _setPhaserMix(SoundEffectSettings s, double v) =>
    s.copyWith(phaserMix: v);
bool _enCompressor(SoundEffectSettings s) => s.compressorEnabled;
SoundEffectSettings _tgCompressor(SoundEffectSettings s) =>
    s.copyWith(compressorEnabled: !s.compressorEnabled);
double _getCompThreshold(SoundEffectSettings s) => s.compressorThreshold;
SoundEffectSettings _setCompThreshold(SoundEffectSettings s, double v) =>
    s.copyWith(compressorThreshold: v);
double _getCompRatio(SoundEffectSettings s) => s.compressorRatio;
SoundEffectSettings _setCompRatio(SoundEffectSettings s, double v) =>
    s.copyWith(compressorRatio: v);
double _getCompAttack(SoundEffectSettings s) => s.compressorAttack;
SoundEffectSettings _setCompAttack(SoundEffectSettings s, double v) =>
    s.copyWith(compressorAttack: v);
double _getCompRelease(SoundEffectSettings s) => s.compressorRelease;
SoundEffectSettings _setCompRelease(SoundEffectSettings s, double v) =>
    s.copyWith(compressorRelease: v);
bool _enNoiseGate(SoundEffectSettings s) => s.noiseGateEnabled;
SoundEffectSettings _tgNoiseGate(SoundEffectSettings s) =>
    s.copyWith(noiseGateEnabled: !s.noiseGateEnabled);
double _getNoiseGateThreshold(SoundEffectSettings s) => s.noiseGateThreshold;
SoundEffectSettings _setNoiseGateThreshold(SoundEffectSettings s, double v) =>
    s.copyWith(noiseGateThreshold: v);
bool _enLimiter(SoundEffectSettings s) => s.limiterEnabled;
SoundEffectSettings _tgLimiter(SoundEffectSettings s) =>
    s.copyWith(limiterEnabled: !s.limiterEnabled);
double _getLimiterThreshold(SoundEffectSettings s) => s.limiterThreshold;
SoundEffectSettings _setLimiterThreshold(SoundEffectSettings s, double v) =>
    s.copyWith(limiterThreshold: v);
bool _enExciter(SoundEffectSettings s) => s.exciterEnabled;
SoundEffectSettings _tgExciter(SoundEffectSettings s) =>
    s.copyWith(exciterEnabled: !s.exciterEnabled);
double _getExciterAmount(SoundEffectSettings s) => s.exciterAmount;
SoundEffectSettings _setExciterAmount(SoundEffectSettings s, double v) =>
    s.copyWith(exciterAmount: v);
double _getExciterFreq(SoundEffectSettings s) => s.exciterFrequency;
SoundEffectSettings _setExciterFreq(SoundEffectSettings s, double v) =>
    s.copyWith(exciterFrequency: v);
bool _enSubBass(SoundEffectSettings s) => s.subBassEnabled;
SoundEffectSettings _tgSubBass(SoundEffectSettings s) =>
    s.copyWith(subBassEnabled: !s.subBassEnabled);
double _getSubBassAmount(SoundEffectSettings s) => s.subBassAmount;
SoundEffectSettings _setSubBassAmount(SoundEffectSettings s, double v) =>
    s.copyWith(subBassAmount: v);
double _getSubBassFreq(SoundEffectSettings s) => s.subBassFrequency;
SoundEffectSettings _setSubBassFreq(SoundEffectSettings s, double v) =>
    s.copyWith(subBassFrequency: v);
bool _enLoFi(SoundEffectSettings s) => s.loFiEnabled;
SoundEffectSettings _tgLoFi(SoundEffectSettings s) =>
    s.copyWith(loFiEnabled: !s.loFiEnabled);
double _getLoFiRate(SoundEffectSettings s) => s.loFiSampleRate;
SoundEffectSettings _setLoFiRate(SoundEffectSettings s, double v) =>
    s.copyWith(loFiSampleRate: v);
double _getLoFiBit(SoundEffectSettings s) => s.loFiBitDepth;
SoundEffectSettings _setLoFiBit(SoundEffectSettings s, double v) =>
    s.copyWith(loFiBitDepth: v);
bool _enStereoWiden(SoundEffectSettings s) => s.stereoWidenEnabled;
SoundEffectSettings _tgStereoWiden(SoundEffectSettings s) =>
    s.copyWith(stereoWidenEnabled: !s.stereoWidenEnabled);
double _getStereoWiden(SoundEffectSettings s) => s.stereoWidenAmount;
SoundEffectSettings _setStereoWiden(SoundEffectSettings s, double v) =>
    s.copyWith(stereoWidenAmount: v);
bool _enMonoMerge(SoundEffectSettings s) => s.monoMerge;
SoundEffectSettings _tgMonoMerge(SoundEffectSettings s) =>
    s.copyWith(monoMerge: !s.monoMerge);
bool _enChannelSwap(SoundEffectSettings s) => s.channelSwap;
SoundEffectSettings _tgChannelSwap(SoundEffectSettings s) =>
    s.copyWith(channelSwap: !s.channelSwap);
bool _enV4a(SoundEffectSettings s) => s.v4aEnabled;
SoundEffectSettings _tgV4a(SoundEffectSettings s) =>
    s.copyWith(v4aEnabled: !s.v4aEnabled);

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
