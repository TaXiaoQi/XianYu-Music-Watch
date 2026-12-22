part of 'sound_effect_provider.dart';

/// 均衡器预设（名称 + 10 段增益）。
class EqPreset {
  final String name;
  final List<double> gains;
  const EqPreset(this.name, this.gains);
}

List<EqPreset> get eqPresets => <EqPreset>[
  EqPreset(tr('默认'), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  EqPreset(tr('流行'), [-1, 0, 1, 2, 2, 1, 0, -1, -1, -1]),
  EqPreset(tr('摇滚'), [3, 2, 1, 0, -1, -1, 0, 1, 2, 3]),
  EqPreset(tr('爵士'), [2, 1, 0, 1, 1, 0, -1, 0, 1, 2]),
  EqPreset(tr('古典'), [2, 1, 0, -1, -1, -1, 0, 1, 2, 3]),
  EqPreset(tr('电子'), [3, 2, 1, 0, -1, 0, 1, 2, 3, 4]),
  EqPreset(tr('低音增强'), [4, 3, 2, 1, 0, 0, 0, 0, 0, 0]),
  EqPreset(tr('人声'), [-1, -1, -1, 1, 2, 3, 2, 1, 0, -1]),
  EqPreset(tr('高音增强'), [0, 0, 0, 0, 0, 1, 2, 3, 4, 4]),
];

/// 混响预设（卷积或算法参数）。
class ReverbPreset {
  final String label;
  final int dry;
  final int wet;
  const ReverbPreset(this.label, this.dry, this.wet);
}

List<ReverbPreset> get reverbPresets => <ReverbPreset>[
  ReverbPreset(tr('大厅'), 80, 40),
  ReverbPreset(tr('房间'), 85, 30),
  ReverbPreset(tr('浴室'), 75, 50),
  ReverbPreset(tr('隧道'), 70, 60),
  ReverbPreset(tr('峡谷'), 65, 55),
  ReverbPreset(tr('教堂'), 60, 45),
];

List<ReverbPreset> get algoReverbPresets => <ReverbPreset>[
  ReverbPreset(tr('算法大厅'), 85, 40),
  ReverbPreset(tr('算法房间'), 90, 30),
  ReverbPreset(tr('算法板式'), 80, 50),
  ReverbPreset(tr('算法弹簧'), 88, 35),
];

/// 音效设置模型（EQ、变速变调、混响、空间与高级音效）。
class SoundEffectSettings {
  final double pitchShift;
  final double playbackRate;
  final bool preservesPitch;
  final String reverbKind;
  final String reverbPreset;
  final double reverbDry;
  final double reverbWet;
  final String spatialMode;
  final double spatialSpeed;
  final double spatialRadius;
  final double spatialIntensity;
  final String virtualSurroundMode;
  final double virtualSurroundSpread;
  final bool vocalRemoval;
  final bool vibratoEnabled;
  final double vibratoRate;
  final double vibratoDepth;
  final bool tremoloEnabled;
  final double tremoloRate;
  final double tremoloDepth;
  final bool bassBoostEnabled;
  final double bassBoostGain;
  final bool bassBoostDynamic;
  final bool trebleEnabled;
  final double trebleGain;
  final bool distortionEnabled;
  final double distortionAmount;
  final String distortionType;
  final bool delayEnabled;
  final double delayTime;
  final double delayFeedback;
  final double delayMix;
  final String delayType;
  final bool flangerEnabled;
  final double flangerRate;
  final double flangerDepth;
  final double flangerFeedback;
  final double flangerMix;
  final bool phaserEnabled;
  final double phaserRate;
  final double phaserDepth;
  final double phaserFeedback;
  final double phaserMix;
  final bool compressorEnabled;
  final double compressorThreshold;
  final double compressorRatio;
  final double compressorAttack;
  final double compressorRelease;
  final bool noiseGateEnabled;
  final double noiseGateThreshold;
  final bool limiterEnabled;
  final double limiterThreshold;
  final bool exciterEnabled;
  final double exciterAmount;
  final double exciterFrequency;
  final bool subBassEnabled;
  final double subBassAmount;
  final double subBassFrequency;
  final bool loFiEnabled;
  final double loFiSampleRate;
  final double loFiBitDepth;
  final bool stereoWidenEnabled;
  final double stereoWidenAmount;
  final bool monoMerge;
  final bool channelSwap;
  final bool v4aEnabled;
  final bool bypass;
  final double audioBoost;
  final List<double> eqGains;

  const SoundEffectSettings({
    this.pitchShift = 100,
    this.playbackRate = 100,
    this.preservesPitch = true,
    this.reverbKind = 'none',
    this.reverbPreset = '',
    this.reverbDry = 0,
    this.reverbWet = 0,
    this.spatialMode = 'none',
    this.spatialSpeed = 10,
    this.spatialRadius = 5,
    this.spatialIntensity = 9,
    this.virtualSurroundMode = '7.1',
    this.virtualSurroundSpread = 10,
    this.vocalRemoval = false,
    this.vibratoEnabled = false,
    this.vibratoRate = 5,
    this.vibratoDepth = 3,
    this.tremoloEnabled = false,
    this.tremoloRate = 6,
    this.tremoloDepth = 30,
    this.bassBoostEnabled = false,
    this.bassBoostGain = 6,
    this.bassBoostDynamic = true,
    this.trebleEnabled = false,
    this.trebleGain = 6,
    this.distortionEnabled = false,
    this.distortionAmount = 10,
    this.distortionType = 'soft',
    this.delayEnabled = false,
    this.delayTime = 300,
    this.delayFeedback = 40,
    this.delayMix = 30,
    this.delayType = 'single',
    this.flangerEnabled = false,
    this.flangerRate = 0.5,
    this.flangerDepth = 2,
    this.flangerFeedback = 30,
    this.flangerMix = 35,
    this.phaserEnabled = false,
    this.phaserRate = 0.5,
    this.phaserDepth = 1,
    this.phaserFeedback = 30,
    this.phaserMix = 50,
    this.compressorEnabled = false,
    this.compressorThreshold = -18,
    this.compressorRatio = 4,
    this.compressorAttack = 8,
    this.compressorRelease = 400,
    this.noiseGateEnabled = false,
    this.noiseGateThreshold = -60,
    this.limiterEnabled = false,
    this.limiterThreshold = -1,
    this.exciterEnabled = false,
    this.exciterAmount = 20,
    this.exciterFrequency = 3000,
    this.subBassEnabled = false,
    this.subBassAmount = 30,
    this.subBassFrequency = 120,
    this.loFiEnabled = false,
    this.loFiSampleRate = 8000,
    this.loFiBitDepth = 8,
    this.stereoWidenEnabled = false,
    this.stereoWidenAmount = 1.5,
    this.monoMerge = false,
    this.channelSwap = false,
    this.v4aEnabled = false,
    this.bypass = false,
    this.audioBoost = 0,
    this.eqGains = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  });

  SoundEffectSettings copyWith({
    double? pitchShift,
    double? playbackRate,
    bool? preservesPitch,
    String? reverbKind,
    String? reverbPreset,
    double? reverbDry,
    double? reverbWet,
    String? spatialMode,
    double? spatialSpeed,
    double? spatialRadius,
    double? spatialIntensity,
    String? virtualSurroundMode,
    double? virtualSurroundSpread,
    bool? vocalRemoval,
    bool? vibratoEnabled,
    double? vibratoRate,
    double? vibratoDepth,
    bool? tremoloEnabled,
    double? tremoloRate,
    double? tremoloDepth,
    bool? bassBoostEnabled,
    double? bassBoostGain,
    bool? bassBoostDynamic,
    bool? trebleEnabled,
    double? trebleGain,
    bool? distortionEnabled,
    double? distortionAmount,
    String? distortionType,
    bool? delayEnabled,
    double? delayTime,
    double? delayFeedback,
    double? delayMix,
    String? delayType,
    bool? flangerEnabled,
    double? flangerRate,
    double? flangerDepth,
    double? flangerFeedback,
    double? flangerMix,
    bool? phaserEnabled,
    double? phaserRate,
    double? phaserDepth,
    double? phaserFeedback,
    double? phaserMix,
    bool? compressorEnabled,
    double? compressorThreshold,
    double? compressorRatio,
    double? compressorAttack,
    double? compressorRelease,
    bool? noiseGateEnabled,
    double? noiseGateThreshold,
    bool? limiterEnabled,
    double? limiterThreshold,
    bool? exciterEnabled,
    double? exciterAmount,
    double? exciterFrequency,
    bool? subBassEnabled,
    double? subBassAmount,
    double? subBassFrequency,
    bool? loFiEnabled,
    double? loFiSampleRate,
    double? loFiBitDepth,
    bool? stereoWidenEnabled,
    double? stereoWidenAmount,
    bool? monoMerge,
    bool? channelSwap,
    bool? v4aEnabled,
    bool? bypass,
    double? audioBoost,
    List<double>? eqGains,
  }) {
    return SoundEffectSettings(
      pitchShift: pitchShift ?? this.pitchShift,
      playbackRate: playbackRate ?? this.playbackRate,
      preservesPitch: preservesPitch ?? this.preservesPitch,
      reverbKind: reverbKind ?? this.reverbKind,
      reverbPreset: reverbPreset ?? this.reverbPreset,
      reverbDry: reverbDry ?? this.reverbDry,
      reverbWet: reverbWet ?? this.reverbWet,
      spatialMode: spatialMode ?? this.spatialMode,
      spatialSpeed: spatialSpeed ?? this.spatialSpeed,
      spatialRadius: spatialRadius ?? this.spatialRadius,
      spatialIntensity: spatialIntensity ?? this.spatialIntensity,
      virtualSurroundMode: virtualSurroundMode ?? this.virtualSurroundMode,
      virtualSurroundSpread:
          virtualSurroundSpread ?? this.virtualSurroundSpread,
      vocalRemoval: vocalRemoval ?? this.vocalRemoval,
      vibratoEnabled: vibratoEnabled ?? this.vibratoEnabled,
      vibratoRate: vibratoRate ?? this.vibratoRate,
      vibratoDepth: vibratoDepth ?? this.vibratoDepth,
      tremoloEnabled: tremoloEnabled ?? this.tremoloEnabled,
      tremoloRate: tremoloRate ?? this.tremoloRate,
      tremoloDepth: tremoloDepth ?? this.tremoloDepth,
      bassBoostEnabled: bassBoostEnabled ?? this.bassBoostEnabled,
      bassBoostGain: bassBoostGain ?? this.bassBoostGain,
      bassBoostDynamic: bassBoostDynamic ?? this.bassBoostDynamic,
      trebleEnabled: trebleEnabled ?? this.trebleEnabled,
      trebleGain: trebleGain ?? this.trebleGain,
      distortionEnabled: distortionEnabled ?? this.distortionEnabled,
      distortionAmount: distortionAmount ?? this.distortionAmount,
      distortionType: distortionType ?? this.distortionType,
      delayEnabled: delayEnabled ?? this.delayEnabled,
      delayTime: delayTime ?? this.delayTime,
      delayFeedback: delayFeedback ?? this.delayFeedback,
      delayMix: delayMix ?? this.delayMix,
      delayType: delayType ?? this.delayType,
      flangerEnabled: flangerEnabled ?? this.flangerEnabled,
      flangerRate: flangerRate ?? this.flangerRate,
      flangerDepth: flangerDepth ?? this.flangerDepth,
      flangerFeedback: flangerFeedback ?? this.flangerFeedback,
      flangerMix: flangerMix ?? this.flangerMix,
      phaserEnabled: phaserEnabled ?? this.phaserEnabled,
      phaserRate: phaserRate ?? this.phaserRate,
      phaserDepth: phaserDepth ?? this.phaserDepth,
      phaserFeedback: phaserFeedback ?? this.phaserFeedback,
      phaserMix: phaserMix ?? this.phaserMix,
      compressorEnabled: compressorEnabled ?? this.compressorEnabled,
      compressorThreshold: compressorThreshold ?? this.compressorThreshold,
      compressorRatio: compressorRatio ?? this.compressorRatio,
      compressorAttack: compressorAttack ?? this.compressorAttack,
      compressorRelease: compressorRelease ?? this.compressorRelease,
      noiseGateEnabled: noiseGateEnabled ?? this.noiseGateEnabled,
      noiseGateThreshold: noiseGateThreshold ?? this.noiseGateThreshold,
      limiterEnabled: limiterEnabled ?? this.limiterEnabled,
      limiterThreshold: limiterThreshold ?? this.limiterThreshold,
      exciterEnabled: exciterEnabled ?? this.exciterEnabled,
      exciterAmount: exciterAmount ?? this.exciterAmount,
      exciterFrequency: exciterFrequency ?? this.exciterFrequency,
      subBassEnabled: subBassEnabled ?? this.subBassEnabled,
      subBassAmount: subBassAmount ?? this.subBassAmount,
      subBassFrequency: subBassFrequency ?? this.subBassFrequency,
      loFiEnabled: loFiEnabled ?? this.loFiEnabled,
      loFiSampleRate: loFiSampleRate ?? this.loFiSampleRate,
      loFiBitDepth: loFiBitDepth ?? this.loFiBitDepth,
      stereoWidenEnabled: stereoWidenEnabled ?? this.stereoWidenEnabled,
      stereoWidenAmount: stereoWidenAmount ?? this.stereoWidenAmount,
      monoMerge: monoMerge ?? this.monoMerge,
      channelSwap: channelSwap ?? this.channelSwap,
      v4aEnabled: v4aEnabled ?? this.v4aEnabled,
      bypass: bypass ?? this.bypass,
      audioBoost: audioBoost ?? this.audioBoost,
      eqGains: eqGains ?? this.eqGains,
    );
  }

  Map<String, dynamic> toRustJson() => {
    'pitchShift': pitchShift,
    'playbackRate': playbackRate,
    'preservesPitch': preservesPitch,
    'reverbKind': reverbKind,
    'reverbPreset': reverbPreset,
    'reverbDry': _clamp01(reverbDry),
    'reverbWet': _clamp01(reverbWet),
    'spatialMode': spatialMode,
    'spatialSpeed': spatialSpeed,
    'spatialRadius': spatialRadius,
    'spatialIntensity': spatialIntensity,
    'virtualSurroundMode': virtualSurroundMode,
    'virtualSurroundSpread': virtualSurroundSpread,
    'vocalRemoval': vocalRemoval,
    'vibrato': {
      'enabled': vibratoEnabled,
      'rate': vibratoRate,
      'depth': vibratoDepth,
    },
    'tremolo': {
      'enabled': tremoloEnabled,
      'rate': tremoloRate,
      'depth': tremoloDepth,
    },
    'bassBoost': {
      'enabled': bassBoostEnabled,
      'gain': bassBoostGain,
      'dynamic': bassBoostDynamic,
    },
    'treble': {'enabled': trebleEnabled, 'gain': trebleGain},
    'distortion': {
      'enabled': distortionEnabled,
      'amount': distortionAmount,
      'distortionType': distortionType,
    },
    'delay': {
      'enabled': delayEnabled,
      'timeMs': delayTime,
      'feedback': delayFeedback,
      'mix': delayMix,
      'delayType': delayType,
    },
    'flanger': {
      'enabled': flangerEnabled,
      'rate': flangerRate,
      'depth': flangerDepth,
      'feedback': flangerFeedback,
      'mix': flangerMix,
    },
    'phaser': {
      'enabled': phaserEnabled,
      'rate': phaserRate,
      'depth': phaserDepth,
      'feedback': phaserFeedback,
      'mix': phaserMix,
    },
    'compressor': {
      'enabled': compressorEnabled,
      'threshold': compressorThreshold,
      'ratio': compressorRatio,
      'attack': compressorAttack,
      'release': compressorRelease,
    },
    'noiseGate': {'enabled': noiseGateEnabled, 'threshold': noiseGateThreshold},
    'limiter': {'enabled': limiterEnabled, 'threshold': limiterThreshold},
    'exciter': {
      'enabled': exciterEnabled,
      'amount': exciterAmount,
      'frequency': exciterFrequency,
    },
    'subBass': {
      'enabled': subBassEnabled,
      'amount': subBassAmount,
      'frequency': subBassFrequency,
    },
    'loFi': {
      'enabled': loFiEnabled,
      'sampleRate': loFiSampleRate,
      'bitDepth': loFiBitDepth,
    },
    'stereoWiden': {'enabled': stereoWidenEnabled, 'amount': stereoWidenAmount},
    'monoMerge': monoMerge,
    'channelSwap': channelSwap,
    'v4aEnabled': v4aEnabled,
    'bypass': bypass,
    'audioBoost': audioBoost,
  };

  static double _clamp01(double v) => v.clamp(0.0, 1.0).toDouble();

  Map<String, dynamic> toJson() => {
    'pitchShift': pitchShift,
    'playbackRate': playbackRate,
    'preservesPitch': preservesPitch,
    'reverbKind': reverbKind,
    'reverbPreset': reverbPreset,
    'reverbDry': reverbDry,
    'reverbWet': reverbWet,
    'spatialMode': spatialMode,
    'spatialSpeed': spatialSpeed,
    'spatialRadius': spatialRadius,
    'spatialIntensity': spatialIntensity,
    'virtualSurroundMode': virtualSurroundMode,
    'virtualSurroundSpread': virtualSurroundSpread,
    'vocalRemoval': vocalRemoval,
    'vibratoEnabled': vibratoEnabled,
    'vibratoRate': vibratoRate,
    'vibratoDepth': vibratoDepth,
    'tremoloEnabled': tremoloEnabled,
    'tremoloRate': tremoloRate,
    'tremoloDepth': tremoloDepth,
    'bassBoostEnabled': bassBoostEnabled,
    'bassBoostGain': bassBoostGain,
    'bassBoostDynamic': bassBoostDynamic,
    'trebleEnabled': trebleEnabled,
    'trebleGain': trebleGain,
    'distortionEnabled': distortionEnabled,
    'distortionAmount': distortionAmount,
    'distortionType': distortionType,
    'delayEnabled': delayEnabled,
    'delayTime': delayTime,
    'delayFeedback': delayFeedback,
    'delayMix': delayMix,
    'delayType': delayType,
    'flangerEnabled': flangerEnabled,
    'flangerRate': flangerRate,
    'flangerDepth': flangerDepth,
    'flangerFeedback': flangerFeedback,
    'flangerMix': flangerMix,
    'phaserEnabled': phaserEnabled,
    'phaserRate': phaserRate,
    'phaserDepth': phaserDepth,
    'phaserFeedback': phaserFeedback,
    'phaserMix': phaserMix,
    'compressorEnabled': compressorEnabled,
    'compressorThreshold': compressorThreshold,
    'compressorRatio': compressorRatio,
    'compressorAttack': compressorAttack,
    'compressorRelease': compressorRelease,
    'noiseGateEnabled': noiseGateEnabled,
    'noiseGateThreshold': noiseGateThreshold,
    'limiterEnabled': limiterEnabled,
    'limiterThreshold': limiterThreshold,
    'exciterEnabled': exciterEnabled,
    'exciterAmount': exciterAmount,
    'exciterFrequency': exciterFrequency,
    'subBassEnabled': subBassEnabled,
    'subBassAmount': subBassAmount,
    'subBassFrequency': subBassFrequency,
    'loFiEnabled': loFiEnabled,
    'loFiSampleRate': loFiSampleRate,
    'loFiBitDepth': loFiBitDepth,
    'stereoWidenEnabled': stereoWidenEnabled,
    'stereoWidenAmount': stereoWidenAmount,
    'monoMerge': monoMerge,
    'channelSwap': channelSwap,
    'v4aEnabled': v4aEnabled,
    'bypass': bypass,
    'audioBoost': audioBoost,
    'eqGains': eqGains,
  };

  Map<String, dynamic> toEqualizerRustJson() => {
    'enabled': eqGains.any((g) => g != 0),
    'preamp': 0.0,
    'gains': eqGains,
  };

  factory SoundEffectSettings.fromJson(Map<String, dynamic> j) {
    final s = SoundEffectSettings(
      pitchShift: jsonNumOrNull(j['pitchShift'])?.toDouble() ?? 100,
      playbackRate: jsonNumOrNull(j['playbackRate'])?.toDouble() ?? 100,
      preservesPitch: jsonBoolOrNull(j['preservesPitch']) ?? true,
      reverbKind: jsonStringOrNull(j['reverbKind']) ?? 'none',
      reverbPreset: jsonStringOrNull(j['reverbPreset']) ?? '',
      reverbDry: jsonNumOrNull(j['reverbDry'])?.toDouble() ?? 0,
      reverbWet: jsonNumOrNull(j['reverbWet'])?.toDouble() ?? 0,
      spatialMode: jsonStringOrNull(j['spatialMode']) ?? 'none',
      spatialSpeed: jsonNumOrNull(j['spatialSpeed'])?.toDouble() ?? 10,
      spatialRadius: jsonNumOrNull(j['spatialRadius'])?.toDouble() ?? 5,
      spatialIntensity: jsonNumOrNull(j['spatialIntensity'])?.toDouble() ?? 9,
      virtualSurroundMode: jsonStringOrNull(j['virtualSurroundMode']) ?? '7.1',
      virtualSurroundSpread:
          jsonNumOrNull(j['virtualSurroundSpread'])?.toDouble() ?? 10,
      vocalRemoval: jsonBoolOrNull(j['vocalRemoval']) ?? false,
      vibratoEnabled: jsonBoolOrNull(j['vibratoEnabled']) ?? false,
      vibratoRate: jsonNumOrNull(j['vibratoRate'])?.toDouble() ?? 5,
      vibratoDepth: jsonNumOrNull(j['vibratoDepth'])?.toDouble() ?? 3,
      tremoloEnabled: jsonBoolOrNull(j['tremoloEnabled']) ?? false,
      tremoloRate: jsonNumOrNull(j['tremoloRate'])?.toDouble() ?? 6,
      tremoloDepth: jsonNumOrNull(j['tremoloDepth'])?.toDouble() ?? 30,
      bassBoostEnabled: jsonBoolOrNull(j['bassBoostEnabled']) ?? false,
      bassBoostGain: jsonNumOrNull(j['bassBoostGain'])?.toDouble() ?? 6,
      bassBoostDynamic: jsonBoolOrNull(j['bassBoostDynamic']) ?? true,
      trebleEnabled: jsonBoolOrNull(j['trebleEnabled']) ?? false,
      trebleGain: jsonNumOrNull(j['trebleGain'])?.toDouble() ?? 6,
      distortionEnabled: jsonBoolOrNull(j['distortionEnabled']) ?? false,
      distortionAmount: jsonNumOrNull(j['distortionAmount'])?.toDouble() ?? 10,
      distortionType: jsonStringOrNull(j['distortionType']) ?? 'soft',
      delayEnabled: jsonBoolOrNull(j['delayEnabled']) ?? false,
      delayTime: jsonNumOrNull(j['delayTime'])?.toDouble() ?? 300,
      delayFeedback: jsonNumOrNull(j['delayFeedback'])?.toDouble() ?? 40,
      delayMix: jsonNumOrNull(j['delayMix'])?.toDouble() ?? 30,
      delayType: jsonStringOrNull(j['delayType']) ?? 'single',
      flangerEnabled: jsonBoolOrNull(j['flangerEnabled']) ?? false,
      flangerRate: jsonNumOrNull(j['flangerRate'])?.toDouble() ?? 0.5,
      flangerDepth: jsonNumOrNull(j['flangerDepth'])?.toDouble() ?? 2,
      flangerFeedback: jsonNumOrNull(j['flangerFeedback'])?.toDouble() ?? 30,
      flangerMix: jsonNumOrNull(j['flangerMix'])?.toDouble() ?? 35,
      phaserEnabled: jsonBoolOrNull(j['phaserEnabled']) ?? false,
      phaserRate: jsonNumOrNull(j['phaserRate'])?.toDouble() ?? 0.5,
      phaserDepth: jsonNumOrNull(j['phaserDepth'])?.toDouble() ?? 1,
      phaserFeedback: jsonNumOrNull(j['phaserFeedback'])?.toDouble() ?? 30,
      phaserMix: jsonNumOrNull(j['phaserMix'])?.toDouble() ?? 50,
      compressorEnabled: jsonBoolOrNull(j['compressorEnabled']) ?? false,
      compressorThreshold:
          jsonNumOrNull(j['compressorThreshold'])?.toDouble() ?? -18,
      compressorRatio: jsonNumOrNull(j['compressorRatio'])?.toDouble() ?? 4,
      compressorAttack: jsonNumOrNull(j['compressorAttack'])?.toDouble() ?? 8,
      compressorRelease:
          jsonNumOrNull(j['compressorRelease'])?.toDouble() ?? 400,
      noiseGateEnabled: jsonBoolOrNull(j['noiseGateEnabled']) ?? false,
      noiseGateThreshold:
          jsonNumOrNull(j['noiseGateThreshold'])?.toDouble() ?? -60,
      limiterEnabled: jsonBoolOrNull(j['limiterEnabled']) ?? false,
      limiterThreshold: jsonNumOrNull(j['limiterThreshold'])?.toDouble() ?? -1,
      exciterEnabled: jsonBoolOrNull(j['exciterEnabled']) ?? false,
      exciterAmount: jsonNumOrNull(j['exciterAmount'])?.toDouble() ?? 20,
      exciterFrequency:
          jsonNumOrNull(j['exciterFrequency'])?.toDouble() ?? 3000,
      subBassEnabled: jsonBoolOrNull(j['subBassEnabled']) ?? false,
      subBassAmount: jsonNumOrNull(j['subBassAmount'])?.toDouble() ?? 30,
      subBassFrequency: jsonNumOrNull(j['subBassFrequency'])?.toDouble() ?? 120,
      loFiEnabled: jsonBoolOrNull(j['loFiEnabled']) ?? false,
      loFiSampleRate: jsonNumOrNull(j['loFiSampleRate'])?.toDouble() ?? 8000,
      loFiBitDepth: jsonNumOrNull(j['loFiBitDepth'])?.toDouble() ?? 8,
      stereoWidenEnabled: jsonBoolOrNull(j['stereoWidenEnabled']) ?? false,
      stereoWidenAmount:
          jsonNumOrNull(j['stereoWidenAmount'])?.toDouble() ?? 1.5,
      monoMerge: jsonBoolOrNull(j['monoMerge']) ?? false,
      channelSwap: jsonBoolOrNull(j['channelSwap']) ?? false,
      v4aEnabled: jsonBoolOrNull(j['v4aEnabled']) ?? false,
      bypass: jsonBoolOrNull(j['bypass']) ?? false,
      audioBoost: jsonNumOrNull(j['audioBoost'])?.toDouble() ?? 0,
      eqGains: (jsonListOrNull(j['eqGains']) ?? const [])
          .map((e) => jsonNum(e).toDouble())
          .toList(),
    );
    if (s.eqGains.length != 10) {
      return s.copyWith(eqGains: const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
    }
    return s;
  }
}
