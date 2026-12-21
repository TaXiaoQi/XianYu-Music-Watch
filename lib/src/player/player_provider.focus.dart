part of 'player_provider.dart';

extension PlayerNotifierFocus on PlayerNotifier {
  void _initAudioFocus() {
    unawaited(
      AudioSession.instance.then((session) async {
        try {
          await session.configure(const AudioSessionConfiguration.music());
        } catch (e) {
          AppLog.warn('audio_session', 'configure failed: $e');
        }
        _interruptionSub = session.interruptionEventStream.listen((
          event,
        ) async {
          if (!event.begin) {
            // 临时打断（来电/导航语音）结束：仅当打断期间暂停过且设置允许时
            // 自动恢复。永久焦点丢失（type=unknown）不会有结束事件。
            if (_interruptedByInterruption) {
              _interruptedByInterruption = false;
              final auto =
                  _ref
                      .read(settingsProvider)
                      .valueOrNull
                      ?.autoResumeAfterInterruption ??
                  true;
              if (auto && !state.isPlaying && state.current != null) {
                await _resumeAfterInterruption();
              }
            }
            return;
          }
          if (event.type == AudioInterruptionType.duck) return;
          if (state.isPlaying) {
            _interruptedByInterruption = true;
            await _pauseForInterruption();
          }
        });
      }),
    );
  }

  Future<void> _pauseForInterruption() async {
    try {
      if (_dspActive) {
        await pauseUsbExclusive();
        state = state.copyWith(isPlaying: false);
        _syncPlaybackState();
      } else {
        await _player.pause();
      }
    } catch (e) {
      AppLog.warn('playgate', 'interruption pause failed: $e');
    }
    unawaited(_persistSession());
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      _notifyInterrupted();
    }
  }

  Future<void> _resumeAfterInterruption() async {
    try {
      if (_dspActive) {
        await resumeUsbExclusive();
        state = state.copyWith(isPlaying: true);
        _syncPlaybackState();
      } else {
        await _player.play();
      }
    } catch (e) {
      AppLog.warn('playgate', 'interruption resume failed: $e');
      return;
    }
    unawaited(_persistSession());
  }

  void _notifyInterrupted() {
    final ctx = appNavKey.currentState?.context;
    if (ctx == null || !ctx.mounted) return;
    ScaffoldMessenger.of(ctx).showSnackBar(
      SnackBar(
        content: Text(tr('音频输出被其他应用占用，已暂停')),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}
