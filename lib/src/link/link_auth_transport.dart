part of 'link_provider.dart';

extension LinkControllerAuthTransport on LinkController {
  void _resetAuth() {
    _authTimer?.cancel();
    _authTimer = null;
    _peerAuthed = false;
    _myAuthNonce = null;
    _myEphKey?.wipe();
    _myEphKey = null;
    _myEphB64 = null;
    _sendCipher = null;
    _recvCipher = null;
  }

  /// 生成新的手表临时 X25519 密钥/nonce 并发出 v4 挑战（可携带 grant）。
  void _sendChallenge({String? grant}) {
    _myEphKey?.wipe();
    final key = LinkX25519KeyPair.generate();
    final nonce = randomNonceHex();
    _myEphKey = key;
    _myAuthNonce = nonce;
    _myEphB64 = key.publicKeyBase64;
    _send(
      LinkMessage.authChallenge(nonce: nonce, eph: _myEphB64, grant: grant),
    );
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
        _linkState.phase != LinkPhase.connected) {
      return;
    }
    _sendChallenge();
  }

  Future<String> _newPairSecret() async {
    final fresh = generatePairSecret();
    await writePairSecret(fresh);
    return fresh;
  }

  /// 收到手机回应挑战：{nonce:P, eph:Ppub, proof:phoneProof}。
  /// 验证手机持有配对密钥后，协商 X25519 共享密钥、派生会话密钥并回发确认证明。
  Future<void> _onAuthChallenge(LinkMessage msg) async {
    // 已鉴权后到达的重复/重放挑战一律忽略（不得重置已建立的加密会话）
    if (_peerAuthed) return;
    final phoneNonce = jsonStringOrNull(msg.payload['nonce']) ?? '';
    final phoneEph = jsonStringOrNull(msg.payload['eph']) ?? '';
    final phoneProof = jsonStringOrNull(msg.payload['proof']) ?? '';
    final watchNonce = _myAuthNonce;
    final watchEph = _myEphB64;
    final watchKey = _myEphKey;
    if (phoneNonce.isEmpty ||
        phoneEph.isEmpty ||
        phoneProof.isEmpty ||
        watchNonce == null ||
        watchEph == null ||
        watchKey == null) {
      AppLog.warn('link', '收到不兼容的鉴权挑战（旧版对端？），断开重连');
      _killLink(reschedule: true);
      return;
    }
    var secret = _pairSecret;
    if (secret == null) {
      try {
        secret = await readPairSecret();
        _pairSecret = secret;
      } catch (e) {
        AppLog.warn('link', '读取配对密钥失败: $e');
      }
    }
    if (secret == null) {
      _killLink(reschedule: true);
      return;
    }
    if (_disposed || _linkState.phase != LinkPhase.connected) return;
    final expectedPhone = phoneAuthProofHex(
      secretBase64: secret,
      watchNonce: watchNonce,
      watchEph: watchEph,
      phoneNonce: phoneNonce,
      phoneEph: phoneEph,
    );
    if (!linkConstantTimeEqualsStr(expectedPhone, phoneProof)) {
      AppLog.warn('link', '手机配对密钥校验失败，断开链路');
      _killLink(reschedule: true);
      return;
    }
    List<int> phonePub;
    try {
      phonePub = base64Decode(phoneEph);
    } catch (_) {
      // 兜底：对端临时公钥非法，按鉴权失败断开重连
      _killLink(reschedule: true);
      return;
    }
    if (phonePub.length != 32) {
      _killLink(reschedule: true);
      return;
    }
    final shared = watchKey.agree(phonePub);
    if (shared == null) {
      AppLog.warn('link', 'X25519 协商失败，断开链路');
      _killLink(reschedule: true);
      return;
    }
    try {
      final master = watchLinkMasterKey(
        secret: base64Decode(secret),
        sharedSecret: shared,
        watchNonce: watchNonce,
        watchEph: watchEph,
        phoneNonce: phoneNonce,
        phoneEph: phoneEph,
      );
      // 手表 → 手机用 w2p 密钥，手机 → 手表用 p2w 密钥
      _sendCipher = LinkFrameCipher.derive(master, 'xy-link-v4|w2p');
      _recvCipher = LinkFrameCipher.derive(master, 'xy-link-v4|p2w');
    } catch (e) {
      AppLog.warn('link', '派生链路会话密钥失败: $e');
      _killLink(reschedule: true);
      return;
    }
    // 临时私钥用完即擦除（前向保密）
    watchKey.wipe();
    _myEphKey = null;
    final watchProof = watchAuthProofHex(
      secretBase64: secret,
      watchNonce: watchNonce,
      watchEph: watchEph,
      phoneNonce: phoneNonce,
      phoneEph: phoneEph,
    );
    // 先以明文回发确认证明，再切换到加密模式
    _send(LinkMessage.authProof(proof: watchProof));
    _onPeerAuthed();
  }

  void _onAuthProof(LinkMessage msg) {
    // 已鉴权后到达的重复/杂散 proof 一律忽略，不得拆除健康链路
    if (_peerAuthed) return;
    final request = msg.payload['request'] == true;
    if (request) {
      // 对端无密钥（重装/清数据）：仅用户手动发起的链路才重新授予，
      // 自动重连一律拒绝，防配对失效后被静默放行
      if (_userInitiated && _linkState.phase == LinkPhase.connected) {
        unawaited(_grantNewSecret());
      } else {
        AppLog.warn('link', '对端请求授予配对密钥，但本次非用户发起，拒绝');
        _killLink(reschedule: true);
      }
      return;
    }
    AppLog.warn('link', '收到非预期的鉴权证明，忽略');
  }

  /// 重新生成密钥并发送带 grant 的新挑战（仅用户手动发起的链路）。
  Future<void> _grantNewSecret() async {
    String fresh;
    try {
      fresh = await _newPairSecret();
    } catch (e) {
      AppLog.warn('link', '生成新配对密钥失败: $e');
      _killLink(reschedule: true);
      return;
    }
    _pairSecret = fresh;
    if (_disposed || _linkState.phase != LinkPhase.connected) return;
    _sendChallenge(grant: fresh);
  }

  void _onPeerAuthed() {
    _authTimer?.cancel();
    _authTimer = null;
    _myAuthNonce = null;
    _userInitiated = false;
    if (_peerAuthed) return;
    if (_sendCipher == null || _recvCipher == null) {
      AppLog.warn('link', '鉴权通过但会话密钥未就绪，断开重连');
      _killLink(reschedule: true);
      return;
    }
    _peerAuthed = true;
    AppLog.debug('link', '链路鉴权通过（已启用 v4 加密）');
  }

  // ---- 权限 ----

  void _onPermission(bool granted) {
    if (granted &&
        _linkState.autoEnabled &&
        _linkState.pairedAddress != null &&
        _linkState.phase == LinkPhase.disconnected) {
      _attemptConnect();
    }
  }

  void _send(LinkMessage msg) {
    try {
      // 握手帧保持明文；鉴权通过后所有业务/心跳帧载荷封进加密信封
      final cipher = _sendCipher;
      final outbound =
          (_peerAuthed && cipher != null && !kIsLinkHandshakeType(msg.type))
          ? LinkMessage(
              msg.type,
              cipher.sealPayload(msg.type, jsonEncode(msg.payload)),
            )
          : msg;
      for (final frame in encodeFrames(outbound, nextSeq: _nextSeq)) {
        if (_viaCloud) {
          unawaited(_cloud.send(frame));
        } else {
          unawaited(_channel.send(frame));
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
      final coverPath = _linkCoverPathFor(songId);
      if (coverPath == null) return null;
      final f = File(coverPath);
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
        final sorted = <({File file, DateTime modified})>[];
        for (final e in olds) {
          try {
            sorted.add((file: e, modified: await e.lastModified()));
          } catch (err) {
            AppLog.debug('link', '读取联动封面修改时间失败: $err');
            sorted.add((
              file: e,
              modified: DateTime.fromMillisecondsSinceEpoch(0),
            ));
          }
        }
        sorted.sort((a, b) => b.modified.compareTo(a.modified));
        for (var i = 2; i < sorted.length; i++) {
          try {
            await sorted[i].file.delete();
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
