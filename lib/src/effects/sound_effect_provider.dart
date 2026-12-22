import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../core/json_parse.dart';
import '../i18n/i18n.dart';

part 'sound_effect_models.dart';

final bool kDspPipelineSupported = !kIsWeb && Platform.isAndroid;

const eqFreqLabels = [
  '31',
  '62',
  '125',
  '250',
  '500',
  '1k',
  '2k',
  '4k',
  '8k',
  '16k',
];

/// 音效状态快照（当前设置与自定义 EQ 预设）。
class SoundEffectState {
  final SoundEffectSettings settings;
  final List<CustomEqPreset> customEqPresets;
  const SoundEffectState({
    required this.settings,
    this.customEqPresets = const [],
  });
}

/// 联动通道宿主抽象：由 link_controller 实现，避免本文件反向依赖链路层。
abstract interface class SoundEffectLinkHost {
  bool get fxActive;

  /// 手表 → 手机：转发全量音效设置。
  void sendFx(SoundEffectSettings s);
}

/// 音效状态控制器：本地持久化、DSP 下发与联动远程镜像。
class SoundEffectManager extends StateNotifier<SoundEffectState> {
  SoundEffectManager()
    : super(const SoundEffectState(settings: SoundEffectSettings())) {
    unawaited(_load());
  }

  static const _key = 'xianyu_sound_effect_v1';

  bool _dirty = false;

  /// 联动远程镜像宿主；非空时 UI 修改走「乐观更新 + sendFx 转发」，
  /// 不写本地 prefs（镜像的是手机端设置，避免污染本地配置）。
  SoundEffectLinkHost? _host;

  bool get remoteMirroring => _host != null;

  /// 进入/退出远程镜像模式。退出时丢弃镜像状态，恢复本地持久化设置。
  void linkRemote(bool active, {SoundEffectLinkHost? host}) {
    if (active) {
      if (host == null) return;
      _host = host;
    } else if (_host != null) {
      _host = null;
      _dirty = false;
      unawaited(_load());
    }
  }

  /// 手机推送的权威状态（连接时初始同步 + 修改回执校正），不回发。
  void applyRemote(SoundEffectSettings s) {
    if (_host == null) return;
    state = SoundEffectState(
      settings: s,
      customEqPresets: state.customEqPresets,
    );
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null && raw.isNotEmpty) {
        if (_dirty) return;
        final decoded = decodeJsonMap(raw);
        final settingsRaw = decoded.containsKey('settings')
            ? asJsonMap(decoded['settings'])
            : decoded;
        final s = SoundEffectSettings.fromJson(settingsRaw);
        final customs = (jsonListOrNull(decoded['customEqPresets']) ?? const [])
            .map((e) => CustomEqPreset.fromJson(asJsonMap(e)))
            .toList();
        state = SoundEffectState(settings: s, customEqPresets: customs);
      }
    } catch (e) {
      AppLog.warn('effect', '加载音效设置失败: $e');
    }
  }

  Future<void> _update(
    SoundEffectSettings next, {
    List<CustomEqPreset>? customEqPresets,
  }) async {
    final host = _host;
    if (host != null) {
      if (!host.fxActive) {
        // 连接已断而镜像标志未及时清理：自动回退本地配置
        linkRemote(false);
        return;
      }
      state = SoundEffectState(
        settings: next,
        customEqPresets: customEqPresets ?? state.customEqPresets,
      );
      host.sendFx(next);
      return;
    }
    _dirty = true;
    state = SoundEffectState(
      settings: next,
      customEqPresets: customEqPresets ?? state.customEqPresets,
    );
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final s = state;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          'settings': s.settings.toJson(),
          'customEqPresets': s.customEqPresets.map((p) => p.toJson()).toList(),
        }),
      );
    } catch (e) {
      AppLog.debug('effect', '保存音效设置失败: $e');
    }
  }

  Future<void> set(SoundEffectSettings s) => _update(s);

  Future<void> setEqGain(int index, double value) async {
    final gains = [...state.settings.eqGains];
    gains[index] = value;
    await _update(state.settings.copyWith(eqGains: gains));
  }

  Future<void> applyEqPreset(String name) async {
    for (final p in eqPresets) {
      if (p.name == name) {
        await _update(state.settings.copyWith(eqGains: [...p.gains]));
        return;
      }
    }
  }

  Future<void> resetEq() async {
    await _update(
      state.settings.copyWith(eqGains: const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
    );
  }

  Future<void> resetAll() async {
    await _update(const SoundEffectSettings());
  }
}

/// 用户自定义均衡器预设。
class CustomEqPreset {
  final String name;
  final List<double> gains;
  const CustomEqPreset(this.name, this.gains);

  Map<String, dynamic> toJson() => {'name': name, 'gains': gains};

  factory CustomEqPreset.fromJson(Map<String, dynamic> j) => CustomEqPreset(
    jsonStringOrNull(j['name']) ?? tr('未命名'),
    (jsonListOrNull(j['gains']) ?? const [])
        .map((e) => jsonNum(e).toDouble())
        .toList(),
  );
}

final soundEffectProvider =
    StateNotifierProvider<SoundEffectManager, SoundEffectState>((ref) {
      return SoundEffectManager();
    });
