import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_provider.dart';
import '../core/ambient.dart';
import '../core/application_logger.dart';
import '../effects/sound_effect_provider.dart';
import 'cloud_client.dart';
import 'link_auth.dart';
import 'protocol.dart';
import 'rfcomm_client.dart';

const String kDefaultCloudRelayUrl = 'wss://api.xianyumusic.cn/watch-relay';

enum LinkPhase { disconnected, connecting, connected }

class LinkNowPlaying {
  const LinkNowPlaying({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    this.cover,
    required this.duration,
    this.daily = false,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final String? cover;
  final double duration;

  final bool daily;

  bool get coverIsFile =>
      cover != null && cover!.isNotEmpty && !cover!.startsWith('http');

  static LinkNowPlaying fromPayload(Map<String, dynamic> p) => LinkNowPlaying(
    id: p['id'] as String? ?? '',
    title: p['title'] as String? ?? '',
    artist: p['artist'] as String? ?? '',
    album: p['album'] as String? ?? '',
    cover: p['cover'] as String?,
    duration: (p['duration'] as num?)?.toDouble() ?? 0,
    daily: p['daily'] as bool? ?? false,
  );

  LinkNowPlaying copyWith({String? cover}) => LinkNowPlaying(
    id: id,
    title: title,
    artist: artist,
    album: album,
    cover: cover ?? this.cover,
    duration: duration,
    daily: daily,
  );
}

class LinkState {
  final LinkPhase phase;
  final String phoneName;

  final bool autoEnabled;

  final String? pairedAddress;
  final String? pairedName;

  final LinkNowPlaying? now;
  final bool isPlaying;
  final LinkPlayMode playMode;
  final bool liked;
  final double? volume;

  final double position;

  final bool viaCloud;

  final String? lyricSongId;
  final String? lyricPayload;

  final String incomingName;
  final String incomingAddress;

  /// 手机端 MV 加载进度提示；null = 无 MV 活动态。
  final String? mvPhase;

  const LinkState({
    this.phase = LinkPhase.disconnected,
    this.phoneName = '',
    this.autoEnabled = true,
    this.pairedAddress,
    this.pairedName,
    this.now,
    this.isPlaying = false,
    this.playMode = LinkPlayMode.order,
    this.liked = false,
    this.volume,
    this.position = 0,
    this.viaCloud = false,
    this.lyricSongId,
    this.lyricPayload,
    this.incomingName = '',
    this.incomingAddress = '',
    this.mvPhase,
  });

  LinkState copyWith({
    LinkPhase? phase,
    String? phoneName,
    bool? autoEnabled,
    Object? pairedAddress = _noChange,
    Object? pairedName = _noChange,
    Object? now = _noChange,
    bool? isPlaying,
    LinkPlayMode? playMode,
    bool? liked,
    Object? volume = _noChange,
    double? position,
    bool? viaCloud,
    Object? lyricSongId = _noChange,
    Object? lyricPayload = _noChange,
    String? incomingName,
    String? incomingAddress,
    Object? mvPhase = _noChange,
  }) => LinkState(
    phase: phase ?? this.phase,
    phoneName: phoneName ?? this.phoneName,
    autoEnabled: autoEnabled ?? this.autoEnabled,
    pairedAddress: pairedAddress == _noChange
        ? this.pairedAddress
        : pairedAddress as String?,
    pairedName: pairedName == _noChange
        ? this.pairedName
        : pairedName as String?,
    now: now == _noChange ? this.now : now as LinkNowPlaying?,
    isPlaying: isPlaying ?? this.isPlaying,
    playMode: playMode ?? this.playMode,
    liked: liked ?? this.liked,
    volume: volume == _noChange ? this.volume : volume as double?,
    position: position ?? this.position,
    viaCloud: viaCloud ?? this.viaCloud,
    lyricSongId: lyricSongId == _noChange
        ? this.lyricSongId
        : lyricSongId as String?,
    lyricPayload: lyricPayload == _noChange
        ? this.lyricPayload
        : lyricPayload as String?,
    incomingName: incomingName ?? this.incomingName,
    incomingAddress: incomingAddress ?? this.incomingAddress,
    mvPhase: mvPhase == _noChange ? this.mvPhase : mvPhase as String?,
  );
}

const Object _noChange = Object();

class LinkController extends StateNotifier<LinkState>
    implements SoundEffectLinkHost {
  LinkController() : super(const LinkState());

  final LinkClientChannel _channel = LinkClientChannel();
  final CloudLinkClient _cloud = CloudLinkClient();
  FrameDecoder _decoder = FrameDecoder();
  final int Function() _nextSeq = makeSeqGenerator();

  /// 云端 relay hello 帧携带的登录 token 获取器（由 linkControllerProvider 注入）。
  /// 服务端据此校验并绑定房间归属（渗透 V-08）；未登录返回 null。
  Future<String?> Function()? tokenProvider;

  static const _heartbeatInterval = Duration(seconds: 3);
  static const _deadAfter = Duration(seconds: 10);
  static const _minBackoff = Duration(seconds: 1);

  /// 安卓表整轮重试退避封顶（蓝牙 60s 阶段之间的间隔）。
  static const _maxBackoff = Duration(seconds: 15);

  /// 云上回探蓝牙：首次 20s（手机刚回来时尽快升级），之后每 60s 一轮。
  static const _btProbeFirstDelay = Duration(seconds: 20);

  static const _btProbeInterval = Duration(seconds: 60);

  static const _btProbeTimeoutOf = Duration(seconds: 15);

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _heartbeat;
  Timer? _interpolate;
  Timer? _reconnect;
  Duration _backoff = _minBackoff;

  DateTime _lastFrame = DateTime.fromMillisecondsSinceEpoch(0);

  /// 最近一次手机推送的播放位置与接收时刻，用于秒间插值：
  /// 整秒 +1 的走表会让逐字歌词按秒跳变且与推送回吸互相打架。
  double _posBase = 0;

  DateTime _posAt = DateTime.fromMillisecondsSinceEpoch(0);

  bool _viaCloud = false;

  /// 原生 SPP 通道可用性：Android 恒 true；ohos 由 ets
  /// WatchLinkDispatcher 应答（API 18+ 穿戴设备）；其余平台 false。
  bool _sppAvailable = false;

  String _cloudKey = '';
  String _cloudUrl = '';

  bool _cloudTryActive = false;

  /// 云上回探蓝牙：正在试一轮蓝牙（成功即升级，失败当没发生）。
  bool _btProbing = false;

  Timer? _btProbeTimer;

  /// 单轮回探的收口超时：sppConnect 可能永不回调，不收口会让原生单飞
  /// 标志（ohos connecting / 安卓 connecting+socket）永久卡住。
  Timer? _btProbeTimeout;

  bool _disposed = false;

  /// 当前是否处于联动模式活动态：独立模式不启动 SPP server/云中继/自动重连
  bool _active = false;

  /// 通道监听与原生服务是否已绑定（init 幂等；deactivate 后再次 init 复用）
  bool _bound = false;

  final Map<String, String> _lyricCache = {};

  Completer<String>? _backupAckCompleter;

  // ---- 链路鉴权（HMAC 挑战-应答，未通过前丢弃业务帧） ----

  bool _peerAuthed = false;
  String? _myAuthNonce;
  String? _pairSecret;
  Timer? _authTimer;

  /// 本次链路是否由用户手动发起（选设备/接受配对/重试）：
  /// 仅此场景才允许向对端授予/重授配对密钥。
  bool _userInitiated = false;

  // ---- 音效远程镜像（联动模式下手表音效页镜像手机设置） ----

  SoundEffectManager? _fxMgr;

  /// 注入音效管理器：连接建立/断开时切换其远程镜像模式。
  void attachFx(SoundEffectManager mgr) {
    _fxMgr = mgr;
    _syncFxMirror();
  }

  @override
  set state(LinkState value) {
    final prevPhase = state.phase;
    super.state = value;
    if (prevPhase != value.phase) _syncFxMirror();
  }

  void _syncFxMirror() {
    if (state.phase == LinkPhase.connected) {
      _fxMgr?.linkRemote(true, host: this);
    } else {
      _fxMgr?.linkRemote(false);
    }
  }

  @override
  bool get fxActive => state.phase == LinkPhase.connected;

  @override
  void sendFx(SoundEffectSettings s) {
    _sendCmd(LinkCmdAction.fx, arg: s.toJson());
  }

  /// 联动模式下的倍速：镜像手机音效 playbackRate（手机端统一变速入口）。
  /// 未注入音效管理器时为 null（更多菜单隐藏倍速组）。
  double? get linkedSpeed {
    final mgr = _fxMgr;
    if (mgr == null) return null;
    return mgr.state.settings.playbackRate / 100.0;
  }

  /// 更多菜单倍速 → 控制手机：走音效远程镜像路径（乐观更新 + fx 转发）。
  void setLinkedSpeed(double v) {
    final mgr = _fxMgr;
    if (mgr == null || state.phase != LinkPhase.connected) return;
    final rate = (v * 100).clamp(50.0, 200.0);
    mgr.set(mgr.state.settings.copyWith(playbackRate: rate));
  }

  void Function(String title, String artist)? onBackgroundNowPlaying;

  bool Function()? isAmbient;

  /// 启动/恢复到联动模式时调用（幂等）：首次绑定原生通道与服务，之后仅恢复
  /// 自动连接；独立模式下默认不调用（不启动 SPP server/云中继），除非用户
  /// 在设置里手动连接（[retry]/[selectDevice] 会以 `autoConnect:false` 激活）。
  Future<void> init({bool autoConnect = true}) async {
    if (_disposed) return;
    _active = true;
    if (!_bound) {
      _bound = true;
      _channel.bind();
      _sppAvailable = Platform.isAndroid || await _channel.sppSupported();
      onBackgroundNowPlaying = (title, artist) {
        _channel.notifyNowPlaying(title, artist);
      };
      _subs.add(_channel.onRaw.listen(_onRaw));
      _subs.add(_channel.onConnection.listen(_onConnection));
      _subs.add(_channel.onPermission.listen(_onPermission));
      _subs.add(_channel.onIncomingPair.listen(_onIncomingPair));
      _subs.add(_cloud.onRaw.listen(_onRaw));
      _subs.add(_cloud.onEvent.listen(_onCloudEvent));
      _channel.startServer();
    }
    if (!_active || _disposed) return;

    final prefs = await SharedPreferences.getInstance();
    final addr = prefs.getString('watch.pairedAddress');
    final name = prefs.getString('watch.pairedName');
    // 与设置页开关共用同一个持久化键（旧版 watch.autoEnabled 仅作回退读取）
    final auto = prefs.getBool('watchLinkageEnabled') ??
        prefs.getBool('watch.autoEnabled') ??
        true;
    _cloudKey = prefs.getString('watch.cloudKey') ?? '';
    _cloudUrl = prefs.getString('watch.cloudUrl') ?? '';
    state = state.copyWith(
      autoEnabled: auto,
      pairedAddress: addr,
      pairedName: name,
    );
    if (autoConnect && addr != null && auto && _active) {
      _attemptConnect();
    }
  }

  /// 切到独立模式：停止联动通道活动（断开当前链路、停自动重连/回探/保活），
  /// 不再响应云绑定或回前台触发的自动连接；再次切回联动模式调 [init] 恢复。
  Future<void> deactivate() async {
    _active = false;
    _reconnect?.cancel();
    _reconnect = null;
    _connectWatchdog?.cancel();
    _connectWatchdog = null;
    _stopBtProbe();
    await disconnectManually();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      s.cancel();
    }
    _heartbeat?.cancel();
    _interpolate?.cancel();
    _reconnect?.cancel();
    _connectWatchdog?.cancel();
    _authTimer?.cancel();
    _stopBtProbe();
    _cloud.close();
    _channel.disconnect();
    super.dispose();
  }

  // ---- 用户操作 ----

  Future<void> selectDevice(BondedDevice dev) async {
    // 独立模式下用户手动选设备连接：先按需绑定通道/加载配对信息，再连接
    if (!_active) await init(autoConnect: false);
    _reconnect?.cancel();
    _connectWatchdog?.cancel();
    _userInitiated = true;
    _backoff = _minBackoff;
    state = state.copyWith(
      pairedAddress: dev.address,
      pairedName: dev.name,
      phase: LinkPhase.connecting,
      now: null,
      isPlaying: false,
      position: 0,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('watch.pairedAddress', dev.address);
    await prefs.setString('watch.pairedName', dev.name);
    _attemptConnect();
  }

  Future<void> disconnectManually() async {
    _reconnect?.cancel();
    _resetAuth();
    _userInitiated = false;
    _stopAlive();
    _stopBtProbe();
    _viaCloud = false;
    _cloudTryActive = false;
    state = state.copyWith(
      phase: LinkPhase.disconnected,
      now: null,
      viaCloud: false,
      incomingName: '',
      incomingAddress: '',
    );
    await _cloud.close();
    await _channel.disconnect();
  }

  Future<void> setAutoEnabled(bool v) async {
    if (state.autoEnabled == v) return;
    state = state.copyWith(autoEnabled: v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('watchLinkageEnabled', v);
    await prefs.setBool('watch.autoEnabled', v);
    if (v) {
      if (state.phase == LinkPhase.disconnected) {
        _backoff = _minBackoff;
        _btPhaseStart = null;
        _attemptConnect();
      }
    } else {
      // 关闭联动：停掉所有自动重连/回探，并断开当前连接
      _reconnect?.cancel();
      _connectWatchdog?.cancel();
      _stopBtProbe();
      if (state.phase != LinkPhase.disconnected || _cloudTryActive) {
        await disconnectManually();
      }
    }
  }

  // ---- 控制命令（手表 → 手机） ----

  void toggle() {
    // 鉴权窗口内命令会被 _sendCmd 丢弃，乐观翻图标会造成假反馈
    if (state.phase != LinkPhase.connected || !_peerAuthed) return;
    state = state.copyWith(isPlaying: !state.isPlaying);
    _sendCmd(LinkCmdAction.toggle);
  }
  void next() => _sendCmd(LinkCmdAction.next);
  void prev() => _sendCmd(LinkCmdAction.prev);
  void like() => _sendCmd(LinkCmdAction.like);
  void dislike() => _sendCmd(LinkCmdAction.dislike);
  void cycleMode() => _sendCmd(LinkCmdAction.mode);
  void seek(double pos) => _sendCmd(LinkCmdAction.seek, arg: {'pos': pos});

  void setVolume(double v) =>
      _sendCmd(LinkCmdAction.volume, arg: {'v': v.clamp(0.0, 1.0)});

  Future<void> retry() async {
    // 手动「连接设备」：独立模式下通道未激活时先按需激活（不自动连其它设备）
    if (!_active) await init(autoConnect: false);
    if (_disposed) return;
    _reconnect?.cancel();
    _connectWatchdog?.cancel();
    _userInitiated = true;
    _backoff = _minBackoff;
    _btPhaseStart = null;
    state = state.copyWith(phase: LinkPhase.disconnected);
    _attemptConnect();
  }

  /// 回到前台时主动重查链路，对齐手机端「启动就重连」的行为。
  ///
  /// 手表此前只有两条刷新路径：冷启动 init() 和断连事件回调。一旦卡在
  /// connected（见 _startAlive 注释）或退避计时器还没到期，回到前台不会
  /// 有任何动作，只能靠划掉重启 —— 这正是「腕上端过程中不更新状态」的来源。
  void refreshOnResume() {
    if (_disposed || !_active || !state.autoEnabled) return;
    if (state.phase == LinkPhase.connected) return;
    if (_cloudTryActive) return; // 云正在握手中，让它走完
    _reconnect?.cancel();
    _connectWatchdog?.cancel();
    _backoff = _minBackoff;
    _btPhaseStart = null;
    if (state.phase == LinkPhase.connecting) {
      state = state.copyWith(phase: LinkPhase.disconnected);
    }
    _attemptConnect();
  }

  Future<void> acceptIncoming() async {
    _reconnect?.cancel();
    _userInitiated = true;
    _backoff = _minBackoff;
    final addr = state.incomingAddress;
    final name = state.incomingName;
    state = state.copyWith(
      phase: LinkPhase.connecting,
      pairedAddress: addr.isEmpty ? state.pairedAddress : addr,
      pairedName: name.isEmpty ? state.pairedName : name,
      incomingName: '',
      incomingAddress: '',
    );
    if (addr.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('watch.pairedAddress', addr);
      await prefs.setString('watch.pairedName', name);
    }
    _channel.acceptPair();
  }

  void rejectIncoming() {
    _channel.rejectPair();
    state = state.copyWith(incomingName: '', incomingAddress: '');
  }

  void _onIncomingPair(IncomingPairRequest req) {
    if (!_active || state.phase != LinkPhase.disconnected) {
      _channel.rejectPair();
      return;
    }
    state = state.copyWith(
      incomingName: req.name,
      incomingAddress: req.address,
    );
  }

  Future<List<BondedDevice>> loadPairedDevices() => _channel.pairedDevices();

  Future<bool> hasBluetoothPermission() => _channel.hasPermission();
  Future<void> requestBluetoothPermission() => _channel.requestPermission();

  void _sendCmd(String action, {Map<String, dynamic>? arg}) {
    if (state.phase != LinkPhase.connected || !_peerAuthed) return;
    _send(LinkMessage.cmd(action, arg));
  }

  /// 推送给手机的备份回执结果。
  static const String backupPushSaved = 'saved';
  static const String backupPushCancelled = 'cancelled';
  static const String backupPushTimeout = 'timeout';
  static const String backupPushOffline = 'offline';

  /// 通过联动通道推送备份文件到手机，并等待手机回执。
  /// 返回 saved / cancelled / timeout / offline。未连接且无云中继时返回 offline。
  Future<String> pushBackup({
    required String name,
    required String content,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (state.phase != LinkPhase.connected || !_peerAuthed) {
      return backupPushOffline;
    }
    final pending = Completer<String>();
    _backupAckCompleter = pending;
    try {
      _send(LinkMessage.backupFile(name: name, content: content));
      return await pending.future.timeout(timeout,
          onTimeout: () => backupPushTimeout);
    } finally {
      _backupAckCompleter = null;
    }
  }

  /// 通过联动通道推送运行日志到手机，并等待手机回执
  /// （回执复用 backupAck：手机保存/分享后回 saved，放弃回 cancelled）。
  Future<String> pushLogFile({
    required String name,
    required String content,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (state.phase != LinkPhase.connected || !_peerAuthed) {
      return backupPushOffline;
    }
    final pending = Completer<String>();
    _backupAckCompleter = pending;
    try {
      _send(LinkMessage.watchLogFile(name: name, content: content));
      return await pending.future.timeout(timeout,
          onTimeout: () => backupPushTimeout);
    } finally {
      _backupAckCompleter = null;
    }
  }

  // ---- 连接生命周期 ----

  void _attemptConnect() {
    if (!_active) return;
    if (state.phase == LinkPhase.connected ||
        state.phase == LinkPhase.connecting) {
      return;
    }
    // 无 SPP 原生通道（ohos 低版本设备/其他平台）：直接走云。
    if (!_sppAvailable) {
      if (_cloudKey.isNotEmpty) _tryCloud();
      return;
    }
    final addr = state.pairedAddress;
    if ((addr == null || addr.isEmpty)) {
      if (_cloudKey.isNotEmpty) _tryCloud();
      return;
    }
    // 蓝牙优先持续找：单轮失败/挂死立即开下一轮，累计 60s 无果才转云。
    _btPhaseStart ??= DateTime.now();
    _startBtRound(addr);
  }

  /// 蓝牙阶段累计起点（60s 窗口）；进云/连上后清零。
  DateTime? _btPhaseStart;

  static const _btPhaseBudget = Duration(seconds: 60);

  void _startBtRound(String addr) {
    _wasExpectingConnect = true;
    state = state.copyWith(phase: LinkPhase.connecting);
    _channel.connect(addr);
    _connectWatchdog?.cancel();
    _connectWatchdog = Timer(const Duration(seconds: 15), _onBtRoundTimeout);
  }

  /// 单轮蓝牙超时：窗口未满 60s 继续下一轮（不退避），满则转云兜底。
  void _onBtRoundTimeout() {
    if (state.phase != LinkPhase.connecting || _viaCloud) return;
    final addr = state.pairedAddress;
    final start = _btPhaseStart;
    if (addr != null &&
        addr.isNotEmpty &&
        start != null &&
        DateTime.now().difference(start) < _btPhaseBudget) {
      _channel.disconnect();
      _startBtRound(addr);
      return;
    }
    _btPhaseStart = null;
    _wasExpectingConnect = false;
    _channel.disconnect();
    state = state.copyWith(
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
    state = state.copyWith(incomingName: '', incomingAddress: '');
    if (evt.connected) {
      _onLinkUp(name: evt.name, viaCloud: false);
    } else if (_viaCloud && state.phase == LinkPhase.connected) {
      // 云在通，蓝牙不是当前管道：它的成败一律不影响连接态。
      // 回探失败（或回探中被关掉的旧套接字上报）在这里被吞掉。
    } else {
      final wasConnected = state.phase == LinkPhase.connected;
      _stopAlive();
      _resetAuth();
      state = state.copyWith(
        phase: LinkPhase.disconnected,
        now: null,
        isPlaying: false,
        position: 0,
      );
      // 蓝牙阶段内的单轮失败：窗口未满 60s 继续下一轮（不退避）。
      final start = _btPhaseStart;
      final addr = state.pairedAddress;
      if (!wasConnected &&
          addr != null &&
          addr.isNotEmpty &&
          start != null &&
          DateTime.now().difference(start) < _btPhaseBudget) {
        _startBtRound(addr);
        return;
      }
      if ((wasConnected && state.autoEnabled) || _wasExpectingConnect) {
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
    _btProbeTimer = Timer(_btProbeFirstDelay, () {
      _runBtProbe();
      _btProbeTimer = Timer.periodic(_btProbeInterval, (_) => _runBtProbe());
    });
  }

  void _stopBtProbe() {
    _btProbeTimer?.cancel();
    _btProbeTimer = null;
    _cancelBtProbeTimeout();
    // 正在回探中的连接必须收口：否则安卓侧 socket/connecting 一直挂着，
    // 之后的正常重连会被原生单飞守卫静默吞掉。
    if (_btProbing) _channel.disconnect();
    _btProbing = false;
  }

  void _cancelBtProbeTimeout() {
    _btProbeTimeout?.cancel();
    _btProbeTimeout = null;
  }

  void _runBtProbe() {
    if (_disposed) return;
    if (!_viaCloud || state.phase != LinkPhase.connected) return;
    if (_btProbing) return;
    final addr = state.pairedAddress;
    if (addr == null || addr.isEmpty || !_sppAvailable) return;
    _btProbing = true;
    _channel.connect(addr);
    _cancelBtProbeTimeout();
    _btProbeTimeout = Timer(_btProbeTimeoutOf, () {
      if (!_btProbing) return;
      _btProbing = false;
      // sppConnect 可能永不回调：主动收口，否则原生单飞标志永久卡死，
      // 之后的回探和真正的重连都会被静默吞掉。
      _channel.disconnect();
    });
  }

  // ---- 云端兜底传输 ----

  void _tryCloud() {
    if (!_active) return;
    if (_cloudKey.isEmpty) return;
    if (!state.autoEnabled) return;
    if (_cloudTryActive || state.phase == LinkPhase.connected) return;
    _btPhaseStart = null;
    _cloudTryActive = true;
    state = state.copyWith(phase: LinkPhase.connecting);
    _cloud.connect(
      url: _cloudUrl.isEmpty ? kDefaultCloudRelayUrl : _cloudUrl,
      key: _cloudKey,
      tokenProvider: tokenProvider,
    );
  }

  void _onCloudEvent(CloudLinkEvent evt) {
    switch (evt.kind) {
      case CloudLinkEvent.ready:
        // 蓝牙已在通：云只是兜底，既不抢占也不并存（蓝牙优先），直接关掉。
        if (!_viaCloud && state.phase == LinkPhase.connected) {
          _cloudTryActive = false;
          _cloud.close();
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
        } else if (state.phase == LinkPhase.connecting) {
          _scheduleReconnect();
        }
    }
  }

  void _onLinkUp({required String name, required bool viaCloud}) {
    // 通道独占：采纳一条就关掉另一条。两条管道同时通着时，手表按 _viaCloud
    // 往云发、手机按 _connected 往蓝牙发，双方各说各话 —— 表现就是「连着
    // 但没反应」，且被弃用的一侧套接字再没人回收。
    if (viaCloud) {
      _channel.disconnect();
    } else {
      _cloud.close();
    }
    _cloudTryActive = false;
    _viaCloud = viaCloud;
    _btPhaseStart = null;
    _decoder = FrameDecoder();
    _resetAuth();
    _backoff = _minBackoff;
    _lastFrame = DateTime.now();
    state = state.copyWith(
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
    _startAuth();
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
    state = state.copyWith(
      phase: LinkPhase.disconnected,
      now: null,
      isPlaying: false,
      position: 0,
      viaCloud: false,
    );
    if (wasCloud) {
      _cloud.close();
    } else {
      _channel.disconnect();
    }
    if (reschedule) _scheduleReconnect();
  }

  bool _wasExpectingConnect = false;

  Timer? _connectWatchdog;

  void _scheduleReconnect() {
    if (!_active) return;
    if (!state.autoEnabled) return;
    if (state.pairedAddress == null && _cloudKey.isEmpty) return;
    _reconnect?.cancel();
    // 无 SPP 通道（纯云链路）固定短间隔；有蓝牙链路走整轮退避。
    final delay = _sppAvailable ? _backoff : const Duration(seconds: 5);
    _reconnect = Timer(delay, () {
      _backoff = _backoff * 2 > _maxBackoff ? _maxBackoff : _backoff * 2;
      _attemptConnect();
    });
  }

  // ---- 保活与插值 ----

  void _startAlive() {
    _heartbeat?.cancel();
    _interpolate?.cancel();
    _heartbeat = Timer.periodic(_heartbeatInterval, (_) {
      if (state.phase != LinkPhase.connected) return;
      _send(
        LinkMessage(LinkMsgType.ping, {
          't': DateTime.now().millisecondsSinceEpoch,
        }),
      );
      if (DateTime.now().difference(_lastFrame) > _deadAfter) {
        // 判死后必须 Dart 自愈：两端原生 disconnect() 都不回传
        // onConnection(false)（ohos 甚至没有断连信号，sppRead 无 EOF），
        // 若这里只调 _channel.disconnect() 干等事件，phase 会永久停在
        // connected —— 表现就是「显示已连接但完全没反应」，只能手动断开重连。
        // 覆盖安装新版本杀掉对端进程是这一路径最常见的触发场景。
        _killLink(reschedule: false);
        // 蓝牙刚被判死，再烧满 60s 蓝牙窗口只会让状态迟迟不刷新；
        // 有云 key 就立刻走云兜底，云也不通再退回蓝牙退避重连。
        if (_cloudKey.isNotEmpty && state.autoEnabled) {
          _btPhaseStart = null;
          _tryCloud();
        } else {
          _scheduleReconnect();
        }
      }
    });
    _interpolate = Timer.periodic(const Duration(seconds: 1), (_) {
      if (state.phase != LinkPhase.connected || !state.isPlaying) return;
      if (isAmbient?.call() ?? false) return;
      final now = state.now;
      if (now == null) return;
      final elapsed =
          DateTime.now().difference(_posAt).inMilliseconds / 1000.0;
      final p = _posBase + elapsed;
      final clamped = p >= now.duration ? now.duration : p;
      if ((clamped - state.position).abs() < 0.01) return;
      state = state.copyWith(position: clamped);
    });
  }

  void _stopAlive() {
    _heartbeat?.cancel();
    _heartbeat = null;
    _interpolate?.cancel();
    _interpolate = null;
  }

  // ---- 消息入口 ----

  void _onRaw(Uint8List bytes) {
    _lastFrame = DateTime.now();
    for (final msg in _decoder.feed(bytes)) {
      _onMessage(msg);
    }
  }

  void _onMessage(LinkMessage msg) {
    if (_requiresAuth(msg.type) && !_peerAuthed) {
      AppLog.debug('link', '未鉴权丢弃业务帧: 0x${msg.type.toRadixString(16)}');
      return;
    }
    switch (msg.type) {
      case LinkMsgType.state:
        state = state.copyWith(
          isPlaying: msg.payload['isPlaying'] == true,
          playMode: linkPlayModeFromString(msg.payload['playMode'] as String?),
          liked: msg.payload['liked'] == true,
          volume: (msg.payload['volume'] as num?)?.toDouble(),
          mvPhase: msg.payload['mvPhase'] as String?,
        );
      case LinkMsgType.nowPlaying:
        final now = LinkNowPlaying.fromPayload(msg.payload);
        final preCover = _linkCoverPathFor(now.id);
        final isSameTrack = state.now?.id == now.id;
        if (!isSameTrack) {
          _posBase = 0;
          _posAt = DateTime.now();
        }
        state = state.copyWith(
          now: now,
          position: isSameTrack ? state.position : 0,
        );
        if (preCover != null) {
          File(preCover).exists().then((ok) {
            if (_disposed || !ok || state.now?.id != now.id) return;
            state = state.copyWith(now: state.now!.copyWith(cover: preCover));
          });
        }
        final cachedLyric = _lyricCache[now.id];
        if (cachedLyric != null) {
          state = state.copyWith(
            lyricSongId: now.id,
            lyricPayload: cachedLyric,
          );
        }
        final coverData = msg.payload['coverData'] as String?;
        if (coverData != null && coverData.isNotEmpty) {
          _saveLinkCover(now.id, coverData).then((path) {
            if (_disposed || path == null || state.now?.id != now.id) return;
            state = state.copyWith(now: state.now!.copyWith(cover: path));
          });
        }
        final lifecycle =
            WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
        if (lifecycle != AppLifecycleState.resumed) {
          onBackgroundNowPlaying?.call(now.title, now.artist);
        }
      case LinkMsgType.position:
        if (isAmbient?.call() ?? false) break;
        final pos = (msg.payload['pos'] as num?)?.toDouble() ?? 0;
        _posBase = pos;
        _posAt = DateTime.now();
        state = state.copyWith(position: pos);
      case LinkMsgType.lyric:
        final lyric = msg.payload['lyric'];
        if (lyric is! Map) break;
        final id = lyric['id'] as String?;
        final payload = lyric['payload'] as String?;
        if (id == null || id.isEmpty || payload == null) break;
        state = state.copyWith(lyricSongId: id, lyricPayload: payload);
      case LinkMsgType.precache:
        final p = msg.payload['precache'];
        if (p is! Map) break;
        final pid = p['id'] as String?;
        if (pid == null || pid.isEmpty) break;
        final pcover = p['cover'] as String?;
        if (pcover != null && pcover.isNotEmpty) {
          _saveLinkCover(pid, pcover);
        }
        final plyric = p['lyric'] as String?;
        if (plyric != null && plyric.isNotEmpty) {
          if (_lyricCache.length > 8) _lyricCache.clear();
          _lyricCache[pid] = plyric;
        }
      case LinkMsgType.hello:
        final ver = msg.payload['ver'] as int?;
        if (ver != null && ver < kLinkProtocolVersion) {
          AppLog.warn('link', '对端协议版本过低（$ver），断开重连');
          _killLink(reschedule: true);
        }
      case LinkMsgType.pong:
      case LinkMsgType.bye:
        break;
      case LinkMsgType.authChallenge:
        _onAuthChallenge(msg);
      case LinkMsgType.authProof:
        _onAuthProof(msg);
      case LinkMsgType.effects:
        final fx = msg.payload['fx'];
        if (fx is Map) {
          try {
            _fxMgr?.applyRemote(
              SoundEffectSettings.fromJson(Map<String, dynamic>.from(fx)),
            );
          } catch (e) {
            AppLog.debug('link', '应用远端音效设置失败: $e');
          }
        }
      case LinkMsgType.cloudBind:
        _onCloudBind(msg.payload['cloud_bind']);
      case LinkMsgType.backupAck:
        final result = msg.payload['result'] as String? ?? '';
        final pending = _backupAckCompleter;
        if (pending != null && !pending.isCompleted) {
          pending.complete(result);
        }
      default:
        break;
    }
  }

  Future<void> _onCloudBind(Object? bind) async {
    if (bind is! Map) return;
    final key = bind['key'] as String?;
    final url = bind['url'] as String?;
    if (key == null || key.isEmpty) return;
    _cloudKey = key;
    if (url != null && url.isNotEmpty) _cloudUrl = url;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('watch.cloudKey', _cloudKey);
    if (_cloudUrl.isNotEmpty) {
      await prefs.setString('watch.cloudUrl', _cloudUrl);
    }
    if (_disposed) return;
    if (_active &&
        state.phase == LinkPhase.disconnected &&
        state.autoEnabled) {
      _reconnect?.cancel();
      _backoff = _minBackoff;
      _attemptConnect();
    }
  }

  // ---- 链路鉴权（HMAC-SHA256 挑战-应答，详见 link_auth.dart） ----

  /// 未鉴权前必须丢弃的业务帧（hello/ping/pong/bye/鉴权帧除外）。
  /// cloudBind 尤其关键：否则任意连接方可投喂恶意中继地址与密钥。
  static bool _requiresAuth(int t) =>
      t == LinkMsgType.state ||
      t == LinkMsgType.nowPlaying ||
      t == LinkMsgType.position ||
      t == LinkMsgType.lyric ||
      t == LinkMsgType.precache ||
      t == LinkMsgType.effects ||
      t == LinkMsgType.cloudBind ||
      t == LinkMsgType.backupAck;

  void _resetAuth() {
    _authTimer?.cancel();
    _authTimer = null;
    _peerAuthed = false;
    _myAuthNonce = null;
  }

  /// 链路建立后发起鉴权：手表是密钥唯一授予方，无密钥则生成并持久化。
  Future<void> _startAuth() async {
    _authTimer?.cancel();
    _authTimer = Timer(kLinkAuthTimeout, () {
      if (_disposed || _peerAuthed) return;
      AppLog.warn('link', '链路鉴权超时，断开重连');
      _killLink(reschedule: true);
    });
    if (_pairSecret == null) {
      try {
        _pairSecret = await readPairSecret() ?? await _newPairSecret();
      } catch (e) {
        AppLog.warn('link', '加载配对密钥失败: $e');
        return;
      }
    }
    if (_disposed ||
        _pairSecret == null ||
        state.phase != LinkPhase.connected) {
      return;
    }
    final nonce = randomNonceHex();
    _myAuthNonce = nonce;
    _send(LinkMessage.authChallenge(nonce: nonce));
  }

  Future<String> _newPairSecret() async {
    final fresh = generatePairSecret();
    await writePairSecret(fresh);
    return fresh;
  }

  Future<void> _onAuthChallenge(LinkMessage msg) async {
    final nonce = msg.payload['nonce'] as String? ?? '';
    // grant 仅手机侧消费：手表是授予方，忽略该字段
    var secret = _pairSecret;
    if (secret == null) {
      // _startAuth 的异步加载尚未完成时质询可能先到：按需重读而不是丢弃，
      // 否则对端收不到 proof 会走 10s 超时判死（冷启动首连被踢的根源）
      try {
        secret = await readPairSecret();
        _pairSecret = secret;
      } catch (e) {
        AppLog.warn('link', '读取配对密钥失败: $e');
      }
    }
    if (nonce.isEmpty || secret == null) {
      AppLog.warn('link', '收到鉴权质询但无配对密钥，忽略');
      return;
    }
    _send(LinkMessage.authProof(
      proof: authProofHex(nonceHex: nonce, secretBase64: secret),
    ));
  }

  void _onAuthProof(LinkMessage msg) {
    // 已鉴权后到达的重复/杂散 proof 一律忽略，不得拆除健康链路
    if (_peerAuthed) return;
    final proof = msg.payload['proof'] as String? ?? '';
    final request = msg.payload['request'] == true;
    final nonce = _myAuthNonce;
    final secret = _pairSecret;
    if (nonce != null &&
        secret != null &&
        verifyAuthProof(
          nonceHex: nonce,
          secretBase64: secret,
          proofHex: proof,
        )) {
      _onPeerAuthed();
      return;
    }
    // 对端无密钥（重装/清数据）：仅用户手动发起的链路才重新授予，
    // 自动重连一律拒绝，防配对失效后被静默放行
    if (request && _userInitiated && state.phase == LinkPhase.connected) {
      _grantNewSecret();
      return;
    }
    if (request) {
      AppLog.warn('link', '对端请求授予配对密钥，但本次非用户发起，拒绝');
    } else {
      AppLog.warn('link', '配对密钥校验失败，断开链路');
    }
    _killLink(reschedule: true);
  }

  /// 重新生成密钥授予对端（仅用户手动发起的链路）。
  Future<void> _grantNewSecret() async {
    try {
      _pairSecret = await _newPairSecret();
    } catch (e) {
      AppLog.warn('link', '生成新配对密钥失败: $e');
      _killLink(reschedule: true);
      return;
    }
    if (_disposed || state.phase != LinkPhase.connected) return;
    final nonce = randomNonceHex();
    _myAuthNonce = nonce;
    _send(LinkMessage.authChallenge(nonce: nonce, grant: _pairSecret));
  }

  void _onPeerAuthed() {
    _authTimer?.cancel();
    _authTimer = null;
    _myAuthNonce = null;
    _userInitiated = false;
    if (!_peerAuthed) {
      _peerAuthed = true;
      AppLog.debug('link', '链路鉴权通过');
    }
  }

  // ---- 权限 ----

  void _onPermission(bool granted) {
    if (granted &&
        state.autoEnabled &&
        state.pairedAddress != null &&
        state.phase == LinkPhase.disconnected) {
      _attemptConnect();
    }
  }

  void _send(LinkMessage msg) {
    try {
      for (final frame in encodeFrames(msg, nextSeq: _nextSeq)) {
        if (_viaCloud) {
          _cloud.send(frame);
        } else {
          _channel.send(frame);
        }
      }
    } catch (e) {
      AppLog.warn('link', '发送链路消息失败: $e');
    }
  }

  String? _linkCoverPathFor(String songId) {
    if (songId.isEmpty) return null;
    final digest = sha1.convert(utf8.encode(songId)).toString();
    return '${Directory.systemTemp.path}/xianyu_link_cover_$digest.jpg';
  }

  Future<String?> _saveLinkCover(String songId, String base64Data) async {
    try {
      final bytes = base64Decode(base64Data);
      if (bytes.isEmpty) return null;
      final f = File(_linkCoverPathFor(songId)!);
      await f.writeAsBytes(bytes, flush: true);
      try {
        final dir = Directory.systemTemp;
        final prefix = '${dir.path}/xianyu_link_cover_';
        final olds = <File>[];
        await for (final e in dir.list()) {
          if (e is File && e.path.startsWith(prefix) && e.path != f.path) {
            olds.add(e);
          }
        }
        final sorted = await Future.wait(
          olds.map((e) async {
            try {
              return (e, await e.lastModified());
            } catch (err) {
              AppLog.debug('link', '读取联动封面修改时间失败: $err');
              return (e, DateTime.fromMillisecondsSinceEpoch(0));
            }
          }),
        );
        sorted.sort((a, b) => b.$2.compareTo(a.$2));
        for (var i = 2; i < sorted.length; i++) {
          try {
            await sorted[i].$1.delete();
          } catch (e) {
            AppLog.debug('link', '删除旧联动封面失败: $e');
          }
        }
      } catch (e) {
        AppLog.debug('link', '清理旧联动封面失败: $e');
      }
      return f.path;
    } catch (e) {
      AppLog.warn('link', '保存联动封面失败: $e');
      return null;
    }
  }
}

final linkControllerProvider = StateNotifierProvider<LinkController, LinkState>(
  (ref) {
    final controller = LinkController();
    controller.isAmbient = () => ref.read(ambientModeProvider);
    controller.attachFx(ref.read(soundEffectProvider.notifier));
    // 云端 relay hello 携带登录 token，服务端绑定房间归属（渗透 V-08）。
    controller.tokenProvider =
        () async => ref.read(authProvider.notifier).authToken;
    return controller;
  },
);
