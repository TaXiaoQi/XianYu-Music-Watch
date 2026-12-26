part of 'player_provider.dart';

extension PlayerNotifierQueue on PlayerNotifier {
  Future<void> playQueue(List<QueueItem> items, {int startIndex = 0}) async {
    if (items.isEmpty) return;
    // 防御钳制：调用方传入越界索引时 items[startIndex] 会 RangeError
    // 崩 UI 线程（try 只包到 _playAt），非法索引回落 0
    final start = (startIndex < 0 || startIndex >= items.length)
        ? 0
        : startIndex;
    _shuffleHistory.clear();
    _shuffleFuture.clear();
    state = state.copyWith(
      queue: items,
      queueIndex: start,
      current: items[start],
    );
    try {
      await _playAt(start);
    } catch (e) {
      state = state.copyWith(isPlaying: false, error: e.toString());
    }
  }

  Future<void> clearQueue() async {
    _playEpoch++;
    final activeProbeKey = _activeProbeKey;
    if (activeProbeKey != null) {
      try {
        onlineQualityProbeRegistry.invalidate(activeProbeKey);
      } catch (e) {
        AppLog.debug('play', '清理探测注册失败: $e');
      }
      _activeProbeKey = null;
    }
    _sessionQualityOverride = null;
    await _stopDsp();
    try {
      await _player.stop();
    } catch (e) {
      AppLog.warn('player', '播放器停止失败: $e');
    }
    state = const PlaybackState();
    audioHandler?.clearNowPlaying();
  }

  int _pickNextIndex() {
    final n = state.queue.length;
    if (n == 0) return -1;
    if (state.playMode == 2) {
      return _randomNextIndex();
    }
    if (state.queueIndex < 0) return 0;
    return (state.queueIndex + 1) % n;
  }

  int _randomNextIndex() {
    if (_shuffleFuture.isNotEmpty) {
      final path = _shuffleFuture.removeLast();
      final i = state.queue.indexWhere((q) => q.path == path);
      if (i >= 0) return i;
    }
    final current = state.current;
    if (current != null) {
      _shuffleHistory.add(current.path);
      if (_shuffleHistory.length > 256) _shuffleHistory.removeAt(0);
    }
    return _randomDistinctIndex();
  }

  int _randomPrevIndex() {
    if (_shuffleHistory.isNotEmpty) {
      final path = _shuffleHistory.removeLast();
      final current = state.current;
      if (current != null) _shuffleFuture.add(current.path);
      final i = state.queue.indexWhere((q) => q.path == path);
      if (i >= 0) return i;
    }
    return _randomDistinctIndex();
  }

  int _randomDistinctIndex() {
    final n = state.queue.length;
    if (n <= 1) return 0;
    final cur = state.current?.path;
    final candidates = <int>[];
    for (var i = 0; i < n; i++) {
      if (state.queue[i].path != cur) candidates.add(i);
    }
    if (candidates.isEmpty) return 0;
    return candidates[_rand.nextInt(candidates.length)];
  }
}
