import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_provider.dart';
import '../core/ambient.dart';
import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_parse.dart';
import '../core/link_crypto.dart';
import '../core/safe_url.dart';
import '../effects/sound_effect_provider.dart';
import 'cloud_client.dart';
import 'link_auth.dart';
import 'protocol.dart';
import 'rfcomm_client.dart';

part 'link_auth_transport.dart';
part 'link_connection.dart';
part 'link_messages.dart';

const String kDefaultCloudRelayUrl = 'wss://api.xianyumusic.cn/watch-relay';

/// 联动链路阶段：未连接 / 连接中 / 已连接。
enum LinkPhase { disconnected, connecting, connected }

/// 手机端当前播放曲目信息（含封面、时长与每日推荐标记）。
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

  bool get coverIsFile {
    final c = cover;
    return c != null && c.isNotEmpty && !c.startsWith('http');
  }

  /// 从协议载荷解析曲目信息；缺失字段以空串/0 兜底。
  static LinkNowPlaying fromPayload(Map<String, dynamic> p) => LinkNowPlaying(
    id: jsonStringOrNull(p['id']) ?? '',
    title: jsonStringOrNull(p['title']) ?? '',
    artist: jsonStringOrNull(p['artist']) ?? '',
    album: jsonStringOrNull(p['album']) ?? '',
    cover: jsonStringOrNull(p['cover']),
    duration: jsonNumOrNull(p['duration'])?.toDouble() ?? 0,
    daily: jsonBoolOrNull(p['daily']) ?? false,
  );

  /// 返回仅替换封面字段的新曲目信息。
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

/// 联动状态快照：链路阶段、手机信息、当前曲目、播放/音量/进度、歌词缓存、
/// 来电配对请求等，供联动页面与播放页响应式渲染。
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

  /// 返回替换部分字段后的新状态；可空字段用哨兵区分「不修改」与「清空」。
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
        : jsonStringOrNull(pairedAddress),
    pairedName: pairedName == _noChange
        ? this.pairedName
        : jsonStringOrNull(pairedName),
    now: now == _noChange ? this.now : now as LinkNowPlaying?,
    isPlaying: isPlaying ?? this.isPlaying,
    playMode: playMode ?? this.playMode,
    liked: liked ?? this.liked,
    volume: volume == _noChange ? this.volume : jsonDoubleOrNull(volume),
    position: position ?? this.position,
    viaCloud: viaCloud ?? this.viaCloud,
    lyricSongId: lyricSongId == _noChange
        ? this.lyricSongId
        : jsonStringOrNull(lyricSongId),
    lyricPayload: lyricPayload == _noChange
        ? this.lyricPayload
        : jsonStringOrNull(lyricPayload),
    incomingName: incomingName ?? this.incomingName,
    incomingAddress: incomingAddress ?? this.incomingAddress,
    mvPhase: mvPhase == _noChange ? this.mvPhase : jsonStringOrNull(mvPhase),
  );
}

const Object _noChange = Object();

/// 联动控制器：管理蓝牙 SPP（Android/OHOS）与 WebSocket 云中继的优先级切换、
/// 鉴权握手、心跳保活、自动重连、封面包缓存及与音效/保活/日志的协作。
/// 具体传输、消息处理、鉴权与封面包逻辑拆分在同库 part 扩展中。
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

  /// 云中继地址校验器（由 linkControllerProvider 注入）：cloudBind 下发的
  /// URL 必须为 wss 且与认证后端同主机，防止 token 被发往任意主机。
  Future<bool> Function(Uri uri)? relayUrlValidator;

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

  /// 蓝牙重连阶段起点：用于累计 60s 蓝牙预算，超时后转云兜底/退避。
  DateTime? _btPhaseStart;

  static const _btPhaseBudget = Duration(seconds: 60);

  bool _wasExpectingConnect = false;

  Timer? _connectWatchdog;

  final Map<String, String> _lyricCache = {};

  Completer<String>? _backupAckCompleter;

  // ---- 链路鉴权（HMAC 挑战-应答，未通过前丢弃业务帧） ----

  bool _peerAuthed = false;
  String? _myAuthNonce;
  String? _pairSecret;
  Timer? _authTimer;

  // v4 握手上下文：X25519 临时密钥（握手结束/断开即擦除）
  LinkX25519KeyPair? _myEphKey;
  String? _myEphB64;

  // v4 链路加密：鉴权通过后启用（手表侧 send=w2p / recv=p2w），断开即作废
  LinkFrameCipher? _sendCipher;
  LinkFrameCipher? _recvCipher;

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

  /// StateNotifier 的 state 受保护：part 文件通过这里访问当前链路状态。
  LinkState get _linkState => state;
  set _linkState(LinkState value) => state = value;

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
    unawaited(mgr.set(mgr.state.settings.copyWith(playbackRate: rate)));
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
      onBackgroundNowPlaying = _channel.notifyNowPlaying;
      _subs.add(_channel.onRaw.listen(_onRaw));
      _subs.add(_channel.onConnection.listen(_onConnection));
      _subs.add(_channel.onPermission.listen(_onPermission));
      _subs.add(_channel.onIncomingPair.listen(_onIncomingPair));
      _subs.add(_cloud.onRaw.listen(_onRaw));
      _subs.add(_cloud.onEvent.listen(_onCloudEvent));
      unawaited(_channel.startServer());
    }
    if (!_active || _disposed) return;

    final prefs = await SharedPreferences.getInstance();
    final addr = prefs.getString('watch.pairedAddress');
    final name = prefs.getString('watch.pairedName');
    // 与设置页开关共用同一个持久化键（旧版 watch.autoEnabled 仅作回退读取）
    final auto =
        prefs.getBool('watchLinkageEnabled') ??
        prefs.getBool('watch.autoEnabled') ??
        true;
    _cloudKey = prefs.getString('watch.cloudKey') ?? '';
    final storedCloudUrl = prefs.getString('watch.cloudUrl') ?? '';
    _cloudUrl = '';
    if (storedCloudUrl.isNotEmpty) {
      final storedUri = Uri.tryParse(storedCloudUrl);
      final validator = relayUrlValidator;
      final trusted =
          storedUri != null && validator != null && await validator(storedUri);
      if (trusted) {
        _cloudUrl = storedCloudUrl;
      } else {
        AppLog.warn('link', '忽略已失效/不可信的云中继地址: $storedCloudUrl');
        unawaited(prefs.remove('watch.cloudUrl'));
      }
    }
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
      unawaited(s.cancel());
    }
    _heartbeat?.cancel();
    _interpolate?.cancel();
    _reconnect?.cancel();
    _connectWatchdog?.cancel();
    _authTimer?.cancel();
    _stopBtProbe();
    unawaited(_cloud.close());
    unawaited(_channel.disconnect());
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
    unawaited(_channel.acceptPair());
  }

  void rejectIncoming() {
    unawaited(_channel.rejectPair());
    state = state.copyWith(incomingName: '', incomingAddress: '');
  }

  void _onIncomingPair(IncomingPairRequest req) {
    if (!_active || state.phase != LinkPhase.disconnected) {
      unawaited(_channel.rejectPair());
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
      return await pending.future.timeout(
        timeout,
        onTimeout: () => backupPushTimeout,
      );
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
      return await pending.future.timeout(
        timeout,
        onTimeout: () => backupPushTimeout,
      );
    } finally {
      _backupAckCompleter = null;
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
}

/// 读取认证后端地址（与 Rust core `read_base_url` 同源），校验云中继 URL：
/// 仅允许 `wss://` 且 host/端口与认证后端一致，避免 token 外泄。
Future<bool> _isTrustedCloudRelayUri(Ref ref, Uri uri) async {
  var baseUrl = defaultAuthBaseUrl;
  try {
    final dir = await ref.read(appDataDirProvider.future);
    final file = File(p.join(dir, 'auth', 'base_url.txt'));
    if (await file.exists()) {
      final saved = (await file.readAsString()).trim();
      if (saved.isNotEmpty) baseUrl = saved;
    }
  } catch (e) {
    AppLog.warn('link', '读取认证后端地址失败，按官方后端校验中继: $e');
  }
  final base = Uri.tryParse(baseUrl);
  final trustedPort = base != null && base.hasPort ? base.port : 443;
  return isTrustedCloudRelayUri(
    uri,
    trustedHost: trustedRelayHostOf(baseUrl),
    trustedPort: trustedPort,
  );
}

final linkControllerProvider = StateNotifierProvider<LinkController, LinkState>(
  (ref) {
    // 云端 relay hello 携带登录 token，服务端绑定房间归属（渗透 V-08）。
    return LinkController()
      ..isAmbient = (() => ref.read(ambientModeProvider))
      ..attachFx(ref.read(soundEffectProvider.notifier))
      ..relayUrlValidator = ((uri) => _isTrustedCloudRelayUri(ref, uri))
      ..tokenProvider = (() async => ref.read(authProvider.notifier).authToken);
  },
);
