// 迅雷云盘 provider（网页版账密登录由弦予账号服务端中转 + 业务经 Rust core）。
//
// 2026-12 安全加固：网页版 client_id/client_secret 等参数不再写入客户端
// 源码或二进制；手表端账密登录改走服务端 action `thunder_login`，仅接收
// 服务端返回的 access/refresh token 与设备号并落本地加密凭据（见
// ThunderProvider.loginViaServer）。客户端不再直连迅雷账号接口。
//
// 业务（列目录/分享/转存/直链）仍经 cloud_remote 桥转发内嵌 Rust
// （rust/src/cloud/thunder.rs），cred 额外存 deviceId/ua 供业务构建请求头。

import '../../core/json_parse.dart';
import '../cloud_provider.dart';
import '../cloud_remote.dart';
import '../cloud_types.dart';
import 'http_login_support.dart' show HttpLoginGate, md5Hex;

/// 迅雷云盘 Provider（HTTP 账密登录由服务端中转）。
class ThunderProvider extends CloudProvider {
  const ThunderProvider();

  @override
  String get id => 'thunder';

  @override
  String get displayName => '迅雷云盘';

  @override
  String get rootPath => '';

  @override
  CloudLoginKind get loginKind => CloudLoginKind.httpPassword;

  @override
  Duration get directLinkTtl => const Duration(minutes: 30);

  @override
  List<CloudLoginField> get loginFields => const [
    CloudLoginField(key: 'username', label: '手机号 / 邮箱'),
    CloudLoginField(key: 'password', label: '密码', obscure: true),
  ];

  // ── 登录（服务端中转，客户端不持有 client_secret）──

  /// 旧直连入口已下线：账密必须经 [loginViaServer] 走服务端中转。
  @override
  Future<CloudAccount> loginWithFields(Map<String, String> fields) {
    throw const CloudException('迅雷云盘账密登录需经弦予账号服务端中转，请更新应用');
  }

  /// 服务端中转登录：回调通常为 `AuthNotifier.requestAction`。
  static Future<CloudAccount> loginViaServer(
    Future<Map<String, dynamic>> Function(
      String action,
      Map<String, dynamic> body,
    )
    requestAction,
    Map<String, String> fields,
  ) async {
    final username = (fields['username'] ?? '').trim();
    final password = fields['password'] ?? '';
    if (username.isEmpty || password.isEmpty) {
      throw const CloudException('请填写账号和密码');
    }
    if (username.length > 128 || password.length > 256) {
      throw const CloudException('账号或密码过长');
    }
    HttpLoginGate.instance.ensureAllowed('thunder');
    HttpLoginGate.instance.recordAttempt('thunder');
    final data = await requestAction('thunder_login', {
      'username': username,
      'password': password,
    });
    final accessToken = jsonStringOrNull(data['access_token']) ?? '';
    final refreshToken = jsonStringOrNull(data['refresh_token']) ?? '';
    if (accessToken.isEmpty) {
      HttpLoginGate.instance.recordFailure('thunder');
      throw const CloudException('账号或密码错误');
    }
    final userId = (jsonStringOrNull(data['user_id']) ?? '').trim();
    final deviceId = (jsonStringOrNull(data['device_id']) ?? '').trim();
    HttpLoginGate.instance.recordSuccess('thunder');
    return CloudAccount(
      provider: 'thunder',
      accountId: userId.isEmpty ? md5Hex(username).substring(0, 12) : userId,
      nickname: username,
      cred: {
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'userId': userId,
        'deviceId': deviceId,
        'ua': CloudProvider.desktopWebviewUa,
      },
      boundAt: DateTime.now(),
    );
  }

  // ── 业务（rust 桥转发）─────────────────────────────────

  @override
  Future<bool> validate(Map<String, String> cred) => rustValidate(id, cred);

  @override
  Future<CloudListResult> listDir(
    Map<String, String> cred,
    String path, {
    String? cursor,
  }) => rustListDir(id, cred, path, cursor: cursor);

  @override
  Future<CloudShareParse> parseShareLink(String url, String? pwd) =>
      rustParseShare(id, url, pwd);

  @override
  Future<List<CloudFile>> transferShareFiles(
    Map<String, String> cred,
    CloudShareParse share,
  ) => rustTransferShare(id, cred, share);

  @override
  Future<CloudDirectLink> getDirectLink(
    Map<String, String> cred,
    CloudFile file,
  ) => rustDirectLink(id, cred, file);
}
