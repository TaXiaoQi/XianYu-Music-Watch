part of 'link_provider.dart';

extension LinkControllerConnection on LinkController {
  // ---- 连接生命周期 ----

  void _attemptConnect() {
    if (!_active) return;
    if (_linkState.phase == LinkPhase.connected ||
        _linkState.phase == LinkPhase.connecting) {
      return;
    }
    // 无 SPP 原生通道（ohos 低版本设备/其他平台）：直接走云。
    if (!_sppAvailable) {
      if (_cloudKey.isNotEmpty) _tryCloud();
      return;
    }
    final addr = _linkState.pairedAddress;
    if (addr == null || addr.isEmpty) {
      if (_cloudKey.isNotEmpty) _tryCloud();
      return;
    }
    // 蓝牙优先持续找：单轮失败/挂死立即开下一轮，累计 60s 无果才转云。
    _btPhaseStart ??= DateTime.now();
    _startBtRound(addr);
  }

  /// 蓝牙阶段累计起点（60s 窗口）；进云/连上后清零。

  void _startBtRound(String addr) {
    _wasExpectingConnect = true;
    _linkState = _linkState.copyWith(phase: LinkPhase.connecting);
    unawaited(_channel.connect(addr));
    _connectWatchdog?.cancel();
    _connectWatchdog = Timer(const Duration(seconds: 15), _onBtRoundTimeout);
  }

  /// 单轮蓝牙超时：窗口未满 60s 继续下一轮（不退避），满则转云兜底。
  void _onBtRoundTimeout() {
    if (_linkState.phase != LinkPhase.connecting || _viaCloud) return;
    final addr = _linkState.pairedAddress;
    final start = _btPhaseStart;
    if (addr != null &&
        addr.isNotEmpty &&
        start != null &&
        DateTime.now().difference(start) < LinkController._btPhaseBudget) {
      unawaited(_channel.disconnect());
      _startBtRound(addr);
      return;
    }
    _btPhaseStart = null;
    _wasExpectingConnect = false;
    unawaited(_channel.disconnect());
    _linkState = _linkState.copyWith(
      phase: LinkPhase.disconnected,
      now: null,
      isPlaying: false,
      position: 0,
    );
    if (_cloudKey.isNotEmpty) {
      _tryCloud();
    } else {
      _scheduleReconnect();
    }
  }

  void _onConnection(LinkConnectionEvent evt) {
    _reconnect?.cancel();
    _connectWatchdog?.cancel();
    _cancelBtProbeTimeout();
    _btProbing = false;
    if (!_active) return;
    _linkState = _linkState.copyWith(incomingName: '', incomingAddress: '');
    if (evt.connected) {
      _onLinkUp(name: evt.name, viaCloud: false);
    } else if (_viaCloud && _linkState.phase == LinkPhase.connected) {
      // 云在通，蓝牙不是当前管道：它的成败一律不影响连接态。
      // 回探失败（或回探中被关掉的旧套接字上报）在这里被吞掉。
    } else {
      final wasConnected = _linkState.phase == LinkPhase.connected;
      _stopAlive();
      _resetAuth();
      _linkState = _linkState.copyWith(
        phase: LinkPhase.disconnected,
        now: null,
        isPlaying: false,
        position: 0,
      );
      // 蓝牙阶段内的单轮失败：窗口未满 60s 继续下一轮（不退避）。
      final start = _btPhaseStart;
      final addr = _linkState.pairedAddress;
      if (!wasConnected &&
          addr != null &&
          addr.isNotEmpty &&
          start != null &&
          DateTime.now().difference(start) < LinkController._btPhaseBudget) {
        _startBtRound(addr);
        return;
      }
      if ((wasConnected && _linkState.autoEnabled) || _wasExpectingConnect) {
        if (_cloudKey.isNotEmpty) {
          _tryCloud();
        } else {
          _scheduleReconnect();
        }
      }
      _wasExpectingConnect = false;
    }
  }

  // ---- 云上回探蓝牙并升级 ----

  /// 云兜底连着时定期试一轮蓝牙，连上就升级到蓝牙（并关掉云）。
  ///
  /// 关键约束：探测不得扰动已连接的 UI 与心跳——不置 connecting、不动
  /// `_lastFrame`；失败时由 `_onConnection` 的云分支吞掉，绝不拆云链路。
  void _startBtProbe() {
    _stopBtProbe();
    _btProbeTimer = Timer(LinkController._btProbeFirstDelay, () {
      _runBtProbe();
      _btProbeTimer = Timer.periodic(
        LinkController._btProbeInterval,
        (_) => _runBtProbe(),
      );
    });
  }

  void _stopBtProbe() {
    _btProbeTimer?.cancel();
    _btProbeTimer = null;
    _cancelBtProbeTimeout();
    // 正在回探中的连接必须收口：否则安卓侧 socket/connecting 一直挂着，
    // 之后的正常重连会被原生单飞守卫静默吞掉。
    if (_btProbing) unawaited(_channel.disconnect());
    _btProbing = false;
  }

  void _cancelBtProbeTimeout() {
    _btProbeTimeout?.cancel();
    _btProbeTimeout = null;
  }

  void _runBtProbe() {
    if (_disposed) return;
    if (!_viaCloud || _linkState.phase != LinkPhase.connected) return;
    if (_btProbing) return;
    final addr = _linkState.pairedAddress;
    if (addr == null || addr.isEmpty || !_sppAvailable) return;
    _btProbing = true;
    unawaited(_channel.connect(addr));
    _cancelBtProbeTimeout();
    _btProbeTimeout = Timer(LinkController._btProbeTimeoutOf, () {
      if (!_btProbing) return;
      _btProbing = false;
      // sppConnect 可能永不回调：主动收口，否则原生单飞标志永久卡死，
      // 之后的回探和真正的重连都会被静默吞掉。
      unawaited(_channel.disconnect());
    });
  }

  // ---- 云端兜底传输 ----

  void _tryCloud() {
    if (!_active) return;
    if (_cloudKey.isEmpty) return;
    if (!_linkState.autoEnabled) return;
    if (_cloudTryActive || _linkState.phase == LinkPhase.connected) return;
    _btPhaseStart = null;
    _cloudTryActive = true;
    _linkState = _linkState.copyWith(phase: LinkPhase.connecting);
    unawaited(
      _cloud.connect(
        url: _cloudUrl.isEmpty ? kDefaultCloudRelayUrl : _cloudUrl,
        key: _cloudKey,
        tokenProvider: tokenProvider,
      ),
    );
  }

  void _onCloudEvent(CloudLinkEvent evt) {
    switch (evt.kind) {
      case CloudLinkEvent.ready:
        // 蓝牙已在通：云只是兜底，既不抢占也不并存（蓝牙优先），直接关掉。
        if (!_viaCloud && _linkState.phase == LinkPhase.connected) {
          _cloudTryActive = false;
          unawaited(_cloud.close());
          break;
        }
        _onLinkUp(name: evt.peerName, viaCloud: true);
      case CloudLinkEvent.peerLost:
        if (_viaCloud) _killLink(reschedule: true);
      case CloudLinkEvent.replaced:
        if (_viaCloud) _killLink(reschedule: false);
      case CloudLinkEvent.closed:
        _cloudTryActive = false;
        if (_viaCloud) {
          _killLink(reschedule: true);
        } else if (_linkState.phase == LinkPhase.connecting) {
          _scheduleReconnect();
        }
    }
  }

  void _onLinkUp({required String name, required bool viaCloud}) {
    // 通道独占：采纳一条就关掉另一条。两条管道同时通着时，手表按 _viaCloud
    // 往云发、手机按 _connected 往蓝牙发，双方各说各话 —— 表现就是「连着
    // 但没反应」，且被弃用的一侧套接字再没人回收。
    if (viaCloud) {
      unawaited(_channel.disconnect());
    } else {
      unawaited(_cloud.close());
    }
    _cloudTryActive = false;
    _viaCloud = viaCloud;
    _btPhaseStart = null;
    _decoder = FrameDecoder();
    _resetAuth();
    _backoff = LinkController._minBackoff;
    _lastFrame = DateTime.now();
    _linkState = _linkState.copyWith(
      phase: LinkPhase.connected,
      phoneName: name,
      now: null,
      isPlaying: false,
      liked: false,
      position: 0,
      viaCloud: viaCloud,
    );
    _send(
      LinkMessage.hello(ver: kLinkProtocolVersion, role: 'watch', name: '弦予腕上'),
    );
    unawaited(_startAuth());
    _startAlive();
    // 走云时开回探（争取升级回蓝牙），走蓝牙时停掉。
    if (viaCloud) {
      _startBtProbe();
    } else {
      _stopBtProbe();
    }
  }

  void _killLink({required bool reschedule}) {
    _stopAlive();
    _stopBtProbe();
    _resetAuth();
    _userInitiated = false;
    final wasCloud = _viaCloud;
    _viaCloud = false;
    _cloudTryActive = false;
    _linkState = _linkState.copyWith(
      phase: LinkPhase.disconnected,
      now: null,
      isPlaying: false,
      position: 0,
      viaCloud: false,
    );
    if (wasCloud) {
      unawaited(_cloud.close());
    } else {
      unawaited(_channel.disconnect());
    }
    if (reschedule) _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (!_active) return;
    if (!_linkState.autoEnabled) return;
    if (_linkState.pairedAddress == null && _cloudKey.isEmpty) return;
    _reconnect?.cancel();
    // 无 SPP 通道（纯云链路）固定短间隔；有蓝牙链路走整轮退避。
    final delay = _sppAvailable ? _backoff : const Duration(seconds: 5);
    _reconnect = Timer(delay, () {
      _backoff = _backoff * 2 > LinkController._maxBackoff
          ? LinkController._maxBackoff
          : _backoff * 2;
      _attemptConnect();
    });
  }
}
