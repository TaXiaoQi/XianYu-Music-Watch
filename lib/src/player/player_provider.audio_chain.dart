part of 'player_provider.dart';

extension PlayerNotifierAudioChain on PlayerNotifier {
  bool _isDspEligible(QueueItem item) =>
      (item.onlineSongJson?.isNotEmpty != true) &&
      !item.path.startsWith('content://') &&
      !item.path.startsWith('cloud://');

  Future<Duration?> _setLocalSource(String path) async {
    if (path.startsWith('content://')) {
      return _player.setUrl(path);
    }
    return _player.setFilePath(path);
  }

  Future<bool> _tryStartDspPipeline(
    String path, {
    required double startAtSecs,
  }) async {
    if (!_dspAvailable) return false;
    if (_dspSkipNextStart) {
      _dspSkipNextStart = false;
      return false;
    }
    try {
      final sfx = _ref.read(soundEffectProvider).settings;
      final vol = _ref.read(settingsProvider).valueOrNull?.volume ?? 1.0;
      await startUsbExclusivePlayback(
        path: path,
        volume: vol,
        startTimeSecs: startAtSecs,
        isPlaying: true,
        volumeBalanceGain: 1.0,
        equalizerSettingsJson: jsonEncode(sfx.toEqualizerRustJson()),
        soundEffectSettingsJson: jsonEncode(sfx.toRustJson()),
        // 跳过静音：腕端暂无设置入口，启动时关闭（运行期可经 set_usb_exclusive_skip_silence 切换）
        skipSilenceEnabled: false,
        skipSilenceThresholdDb: -45.0,
        skipSilenceKeepMs: 500,
      );
      _dspActive = true;
      _startDspPolling();
      return true;
    } catch (e) {
      _dspActive = false;
      if (e.toString().contains('libaaudio')) {
        _dspAvailable = false;
      }
      AppLog.warn('player', '独占播放管线启动失败，回退普通播放: $e');
      return false;
    }
  }

  Future<void> _stopDsp() async {
    _stopDspPolling();
    try {
      await stopUsbExclusivePlayback();
    } catch (e) {
      AppLog.warn('player', '停止独占播放失败: $e');
    }
    _dspActive = false;
  }

  void _startDspPolling() {
    _stopDspPolling();
    _dspTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _pollDsp(),
    );
  }

  void _stopDspPolling() {
    _dspTimer?.cancel();
    _dspTimer = null;
  }

  Future<void> _pollDsp() async {
    // 定时器每 250ms 触发；FFI 往返慢于周期时禁止重叠轮询，否则会重复
    // 触发曲终/断连处理（连续 _playAt 跳歌）。
    if (!_dspActive || _dspPollBusy) return;
    _dspPollBusy = true;
    try {
      final pos = await getUsbExclusivePositionSecs();
      if (!_dspActive) return;
      // 暂停或未推进时位置未变不触发 StateNotifier 通知整页重建
      if (state.position != pos) {
        state = state.copyWith(position: pos);
        _persistPositionDebounced();
      }
      final infoStr = await getUsbExclusiveDeviceInfo();
      if (!_dspActive) return;
      // 设备信息 JSON 串未变化时复用解析结果，避免每 250ms 重复解码分配
      var info = infoStr == _lastDspInfoRaw ? _lastDspInfo : null;
      if (info == null) {
        info = decodeJsonMap(infoStr);
        _lastDspInfoRaw = infoStr;
        _lastDspInfo = info;
      }
      final engineDur = jsonNumOrNull(info['durationSecs'])?.toDouble() ?? 0.0;
      if (engineDur > 0 && engineDur != state.duration) {
        state = state.copyWith(duration: engineDur);
      }
      final dur = state.duration;
      if (info['active'] != true) {
        if (dur > 0 && pos >= dur - 0.3) {
          await _onDspTrackEnd();
        } else {
          await _onDspDisconnect();
        }
        return;
      }
      if (dur > 0 && pos >= dur - 0.3) {
        await _onDspTrackEnd();
      }
    } catch (e) {
      AppLog.warn('player', '独占管线轮询失败: $e');
    } finally {
      _dspPollBusy = false;
    }
  }

  Future<void> _onDspDisconnect() async {
    await _stopDsp();
    _dspSkipNextStart = true;
    state = state.copyWith(isPlaying: false);
    await _playAt(state.queueIndex);
  }

  Future<void> _onDspTrackEnd() async {
    await _stopDsp();
    if (state.playMode == 1) {
      await _playAt(state.queueIndex);
      return;
    }
    final next = _pickNextIndex();
    if (next < 0) {
      state = state.copyWith(isPlaying: false, position: 0);
      _syncPlaybackState();
      return;
    }
    await _playAt(next);
  }

  void _syncDspEffects(SoundEffectSettings s) {
    if (!_dspActive) return;
    _sfxSyncTimer?.cancel();
    _sfxSyncTimer = Timer(const Duration(milliseconds: 50), () async {
      try {
        await setUsbExclusiveEqualizer(
          settingsJson: jsonEncode(s.toEqualizerRustJson()),
        );
        final json = s.toRustJson();
        final rate = s.playbackRate.clamp(50.0, 200.0) * state.speed;
        json['playbackRate'] = rate.clamp(50.0, 200.0);
        await setUsbExclusiveSoundEffect(settingsJson: jsonEncode(json));
      } catch (e) {
        AppLog.warn('player', '音效参数下发失败: $e');
      }
    });
  }

  /// 实际生效的播放倍速：设置倍速 × 音效变速，夹在 0.5x~2.0x
  /// （与 DSP 管线 `_syncDspEffects` 的下发口径保持一致，听歌时长统计同源）
  double combinedPlaybackRate([SoundEffectSettings? sfx]) {
    final s = sfx ?? _ref.read(soundEffectProvider).settings;
    final fxRate = s.playbackRate.clamp(50.0, 200.0) / 100.0;
    final speed = state.speed > 0 ? state.speed : 1.0;
    return (speed * fxRate).clamp(0.5, 2.0).toDouble();
  }

  Future<void> _applyEffectSpeedPitch(SoundEffectSettings s) async {
    if (_dspActive) return;
    try {
      // 非 DSP 播放器同样按「设置倍速 × 音效变速」合成，不能互相覆盖
      await _player.setSpeed(combinedPlaybackRate(s));
      if (s.preservesPitch) {
        await _player.setPitch(1.0);
      } else {
        await _player.setPitch(s.pitchShift.clamp(50.0, 200.0) / 100.0);
      }
    } catch (e) {
      AppLog.warn('player', '倍速/变调应用失败: $e');
    }
  }
}
