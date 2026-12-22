import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/application_logger.dart';
import '../core/json_parse.dart';

/// 云中继链路事件（ready/peer_lost/replaced/closed）。
class CloudLinkEvent {
  const CloudLinkEvent._(this.kind, {this.peerName = ''});

  static const ready = 'ready';

  static const peerLost = 'peer_lost';

  static const replaced = 'replaced';

  static const closed = 'closed';

  final String kind;
  final String peerName;
}

/// WebSocket 云中继客户端（hello/key/token、事件与二进制帧）。
class CloudLinkClient {
  WebSocket? _ws;
  StreamSubscription<dynamic>? _sub;
  bool _closed = true;
  bool _ready = false;
  Timer? _readyTimer;

  final _rawCtrl = StreamController<Uint8List>.broadcast();
  final _eventCtrl = StreamController<CloudLinkEvent>.broadcast();

  Stream<Uint8List> get onRaw => _rawCtrl.stream;

  Stream<CloudLinkEvent> get onEvent => _eventCtrl.stream;

  bool get isConnected => !_closed && _ws != null;

  Future<void> connect({
    required String url,
    required String key,
    String name = '弦予腕上',
    Future<String?> Function()? tokenProvider,
  }) async {
    await close();
    _closed = false;
    try {
      final ws = await WebSocket.connect(url).timeout(
        const Duration(seconds: 8),
        onTimeout: () => throw TimeoutException('relay connect timeout'),
      );
      if (_closed) {
        try {
          await ws.close();
        } catch (e) {
          AppLog.debug('link', '关闭冗余 WebSocket 失败: $e');
        }
        return;
      }
      _ws = ws;
      // 用户 token：服务端据此校验并绑定房间归属（渗透 V-08），未登录不携带。
      String? token;
      final get = tokenProvider;
      if (get != null) {
        try {
          token = await get();
        } catch (e) {
          token = null;
          AppLog.debug('link', '读取云中继登录 token 失败: $e');
        }
      }
      final hello = <String, dynamic>{
        'op': 'hello',
        'role': 'watch',
        'key': key,
        'name': name,
      };
      if (token != null && token.isNotEmpty) hello['token'] = token;
      ws.add(jsonEncode(hello));
      _ready = false;
      _readyTimer?.cancel();
      _readyTimer = Timer(const Duration(seconds: 8), () {
        if (!_closed && !_ready) {
          _eventCtrl.add(const CloudLinkEvent._(CloudLinkEvent.closed));
          unawaited(close());
        }
      });
      _sub = ws.listen(
        (data) {
          if (data is String) {
            _onText(data);
          } else if (data is List<int> && data.isNotEmpty) {
            _rawCtrl.add(data is Uint8List ? data : Uint8List.fromList(data));
          }
        },
        onError: (Object _) {
          _eventCtrl.add(const CloudLinkEvent._(CloudLinkEvent.closed));
          unawaited(close());
        },
        onDone: () {
          _eventCtrl.add(const CloudLinkEvent._(CloudLinkEvent.closed));
          unawaited(close());
        },
        cancelOnError: true,
      );
    } catch (e) {
      AppLog.warn('link', '连接云中继失败: $e');
      _eventCtrl.add(const CloudLinkEvent._(CloudLinkEvent.closed));
      _closed = true;
      _ws = null;
    }
  }

  void _onText(String text) {
    try {
      final map = decodeJsonMap(text);
      switch (map['op']) {
        case 'ready':
          _ready = true;
          _readyTimer?.cancel();
          _eventCtrl.add(
            CloudLinkEvent._(
              CloudLinkEvent.ready,
              peerName: jsonStringOrNull(map['peer']) ?? '',
            ),
          );
        case 'peer_lost':
          _eventCtrl.add(const CloudLinkEvent._(CloudLinkEvent.peerLost));
        case 'replaced':
          _eventCtrl.add(const CloudLinkEvent._(CloudLinkEvent.replaced));
          unawaited(close());
        default:
          break;
      }
    } catch (_) {
      // 下行消息兜底：坏消息不中断链路
    }
  }

  Future<void> send(Uint8List bytes) async {
    final ws = _ws;
    if (ws == null || _closed) return;
    try {
      ws.add(bytes);
    } catch (e) {
      AppLog.warn('link', '云中继发送数据失败: $e');
    }
  }

  Future<void> close() async {
    _closed = true;
    _readyTimer?.cancel();
    _readyTimer = null;
    await _sub?.cancel();
    _sub = null;
    final ws = _ws;
    _ws = null;
    try {
      await ws?.close();
    } catch (e) {
      AppLog.debug('link', '关闭 WebSocket 失败: $e');
    }
  }
}
