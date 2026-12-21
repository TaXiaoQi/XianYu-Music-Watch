import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../cloud/cloud_credentials_store.dart';
import '../core/app_http.dart' show appGet;
import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_parse.dart';
import '../core/secure_store.dart'
    show kTokenSealPrefix, sealToken, unsealToken;
import '../i18n/i18n.dart';
import '../rust/api.dart' as rust;

const defaultAuthBaseUrl = 'https://api.xianyumusic.cn/api';

/// 已验签内测资格响应的本地缓存键（fail-closed：断网凭缓存放行，无缓存/过期则锁）。
const _betaAccessCacheKey = 'beta_access_signed_payload_v1';

/// 登录用户信息模型。
class AuthUser {
  final String id;
  final String username;
  final String nickname;
  final String email;
  final String? avatar;
  final String? ciyuanxiId;
  final String role;

  const AuthUser({
    required this.id,
    required this.username,
    required this.nickname,
    required this.email,
    this.avatar,
    this.ciyuanxiId,
    required this.role,
  });

  factory AuthUser.fromJson(Map<String, dynamic> j) => AuthUser(
    id: (j['id'] ?? '').toString(),
    username: (j['username'] ?? '').toString(),
    nickname: (j['nickname'] ?? '').toString(),
    email: (j['email'] ?? '').toString(),
    avatar: j['avatar']?.toString(),
    ciyuanxiId: j['ciyuanxi_id']?.toString() ?? j['ciyuanxiId']?.toString(),
    role: (j['role'] ?? 'user').toString(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    'nickname': nickname,
    'email': email,
    'avatar': avatar,
    'ciyuanxi_id': ciyuanxiId,
    'role': role,
  };
}

/// 账号登录状态快照（用户、加载/错误、会话过期标记）。
class AuthState {
  final AuthUser? user;
  final bool loading;
  final String? error;

  final bool sessionExpired;

  const AuthState({
    this.user,
    this.loading = false,
    this.error,
    this.sessionExpired = false,
  });

  bool get isLoggedIn => user != null;

  AuthState copyWith({
    AuthUser? user,
    bool? loading,
    String? error,
    bool clearError = false,
    bool? sessionExpired,
  }) => AuthState(
    user: user ?? this.user,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
    sessionExpired: sessionExpired ?? this.sessionExpired,
  );
}

/// 账号认证异常；携带服务端 code 与人机验证标记。
class AuthException implements Exception {
  final String message;
  final int code;

  /// 服务端要求先完成人机验证（由协议层统一判定，UI 不依赖中文文案）。
  final bool captchaRequired;

  AuthException(this.message, {this.code = 0, this.captchaRequired = false});

  @override
  String toString() => message;
}

/// 人机验证题目（captchaId + question）。
class HumanCaptcha {
  final String captchaId;
  final String question;
  const HumanCaptcha({required this.captchaId, required this.question});

  factory HumanCaptcha.fromJson(Map<String, dynamic> j) => HumanCaptcha(
    captchaId: (j['captcha_id'] ?? '').toString(),
    question: (j['question'] ?? '').toString(),
  );
}

/// 服务端人机验证开关与站点配置。
class HumanCaptchaConfig {
  final bool enabled;

  final String provider;
  final String siteKey;
  const HumanCaptchaConfig({
    this.enabled = false,
    this.provider = 'off',
    this.siteKey = '',
  });

  bool get isProviderEnabled =>
      enabled && siteKey.isNotEmpty && provider != 'off';
}

/// 提交给服务端的人机验证答案载荷。
class HumanCaptchaPayload {
  final String captchaId;
  final String captchaAnswer;
  final String providerToken;
  final String provider;
  const HumanCaptchaPayload({
    this.captchaId = '',
    this.captchaAnswer = '',
    this.providerToken = '',
    this.provider = '',
  });

  bool get isProviderToken => providerToken.isNotEmpty;

  Map<String, dynamic> toBodyFields() => isProviderToken
      ? {
          'captcha_token': providerToken,
          'turnstile_token': providerToken,
          'captcha_provider': provider,
        }
      : {'captcha_id': captchaId, 'captcha_answer': captchaAnswer};
}

/// 账号态与认证请求控制器：登录、二维码、验证码、配置与内测验签。
class AuthNotifier extends StateNotifier<AuthState> {
  AuthNotifier(this._ref) : super(const AuthState());

  static (HumanCaptchaConfig, DateTime)? _captchaConfigCache;

  final Ref _ref;
  final Random _rand = Random();
  String? _token;

  AuthState get currentState => state;

  /// 当前登录态 token（未登录为 null）。
  /// 供云端手表链路 relay 在 hello 帧绑定房间归属（渗透 V-08）。
  String? get authToken => _token;

  Future<String> _dataDir() => _ref.read(appDataDirProvider.future);

  Future<String> _deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString('deviceId');
    if (id == null || id.isEmpty) {
      final sb = StringBuffer();
      for (var i = 0; i < 16; i++) {
        sb.write('0123456789abcdef'[_rand.nextInt(16)]);
      }
      id = sb.toString();
      await prefs.setString('deviceId', id);
    }
    return id;
  }

  Future<void> init() async {
    try {
      final dir = await _dataDir();
      // base_url / api_secret 不再由 Dart 侧写盘：Rust 侧缺文件时用内置默认，
      // 自建服务器用户保存的自定义值不会被启动覆盖
      final credsJson = await rust.authGetCredentials(dataDir: dir);
      if (credsJson.trim().isNotEmpty && credsJson != 'null') {
        final j = decodeJsonMap(credsJson);
        final stored = (j['token'] as String?) ?? '';
        final userJson = j['user'];
        AuthUser? user;
        if (userJson is Map<String, dynamic>) {
          user = AuthUser.fromJson(userJson);
        }
        if (stored.isNotEmpty) {
          final token = await unsealToken(stored);
          if (token == null || token.isEmpty) {
            // 加密密钥丢失/密文损坏：会话不可恢复，按未登录处理并清理
            _token = null;
            state = const AuthState();
            try {
              await rust.authClearCredentials(dataDir: dir);
            } catch (e) {
              AppLog.warn('auth', '失效凭据清理失败: $e');
            }
          } else {
            _token = token;
            // 只有 token 解封成功才恢复登录态，避免「有用户无 token」的伪登录
            if (user != null) state = AuthState(user: user);
            if (!stored.startsWith(kTokenSealPrefix)) {
              // 旧版明文 token：升级为加密落盘
              await rust.authSaveCredentials(
                dataDir: dir,
                token: await sealToken(token),
                userJson: jsonEncode(user?.toJson()),
              );
            }
          }
        } else if (userJson != null) {
          // 残留 userJson 但无 token：清理脏凭据
          try {
            await rust.authClearCredentials(dataDir: dir);
          } catch (e) {
            AppLog.warn('auth', '清理无 token 凭据失败: $e');
          }
        }
      }
    } catch (e) {
      AppLog.warn('auth', '凭据恢复失败: $e');
    }
  }

  Future<Map<String, dynamic>> requestAction(
    String action,
    Map<String, dynamic> body,
  ) async {
    final dir = await _dataDir();
    final finalBody = Map<String, dynamic>.from(body);
    final token = _token;
    if (token != null && token.isNotEmpty && !finalBody.containsKey('token')) {
      finalBody['token'] = token;
    }
    final res = await rust.authAuthedRequest(
      dataDir: dir,
      action: action,
      bodyJson: jsonEncode(finalBody),
    );
    final j = decodeJsonMap(res);
    final code = (j['code'] as num?)?.toInt() ?? -1;
    final msg = (j['msg'] as String?) ?? '';
    if (code == 401 &&
        const ['登录状态已失效', '登录已过期', '登录状态与账号不匹配'].any(msg.contains)) {
      await _clearLocalAuth();
      state = const AuthState(sessionExpired: true);
    }
    if (code != 200) {
      final lowerMsg = msg.toLowerCase();
      final captchaRequired =
          code == 428 ||
          lowerMsg.contains('人机验证') ||
          lowerMsg.contains('captcha') ||
          lowerMsg.contains('human verification');
      throw AuthException(
        msg.isNotEmpty ? msg : tr('请求失败（code {code}）', {'code': code}),
        code: code,
        captchaRequired: captchaRequired,
      );
    }
    return asJsonMapOrNull(j['data']) ?? const {};
  }

  static AuthUser mapUser(Map<String, dynamic> j) {
    final nickname = (j['nickname'] ?? '').toString();
    return AuthUser(
      id: (j['user_id'] ?? j['id'] ?? '').toString(),
      username: (j['username'] ?? '').toString(),
      nickname: nickname.isNotEmpty
          ? nickname
          : (j['username'] ?? '').toString(),
      email: (j['email'] ?? '').toString(),
      avatar: (j['avatar_url'] ?? j['avatar'])?.toString(),
      ciyuanxiId: j['ciyuanxi_id']?.toString() ?? j['ciyuanxiId']?.toString(),
      role: (j['role'] ?? 'user').toString(),
    );
  }

  Future<void> login({
    required String ciyuanxiId,
    required String password,
    HumanCaptchaPayload? captcha,
  }) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final data = await requestAction('user_login', {
        'ciyuanxi_id': ciyuanxiId.trim(),
        'password': password,
        'device_id': await _deviceId(),
        if (captcha != null) ...captcha.toBodyFields(),
      });
      final token = data['token'];
      if (token == null || token.toString().isEmpty) {
        throw AuthException(tr('登录响应无效'));
      }
      _token = token.toString();
      final user = AuthNotifier.mapUser(asJsonMapOrNull(data['user']) ?? data);
      state = AuthState(user: user);
      await _persist(token.toString(), user);
    } on AuthException catch (e) {
      state = state.copyWith(loading: false, error: e.message);
    } catch (e) {
      state = state.copyWith(loading: false, error: tr('登录失败：{e}', {'e': e}));
    }
  }

  void setFormError(String msg) {
    state = state.copyWith(error: msg);
  }

  Future<HumanCaptcha> fetchCaptcha() async {
    final data = await requestAction('get_captcha', {'purpose': 'auth'});
    return HumanCaptcha.fromJson(data);
  }

  Future<HumanCaptchaConfig> fetchCaptchaConfig() async {
    final cached = _captchaConfigCache;
    if (cached != null &&
        DateTime.now().difference(cached.$2) < const Duration(minutes: 10)) {
      return cached.$1;
    }
    try {
      final data = await requestAction('email_get_captcha_config', {});
      final cfg = HumanCaptchaConfig(
        enabled:
            (data['enabled'] == true) &&
            (data['site_key'] ?? '').toString().isNotEmpty,
        provider: (data['provider'] ?? 'off').toString(),
        siteKey: (data['site_key'] ?? '').toString(),
      );
      _captchaConfigCache = (cfg, DateTime.now());
      return cfg;
    } catch (e) {
      AppLog.warn('auth', '获取验证码配置失败: $e');
      if (cached != null) return cached.$1;
      return const HumanCaptchaConfig();
    }
  }

  Future<void> verifyCaptcha(HumanCaptchaPayload payload) async {
    if (payload.isProviderToken) return;
    await requestAction('verify_captcha', {
      'purpose': 'auth',
      'captcha_id': payload.captchaId,
      'captcha_answer': payload.captchaAnswer,
    });
  }

  Future<void> _persist(String token, AuthUser user) async {
    final dir = await _dataDir();
    await rust.authSaveCredentials(
      dataDir: dir,
      token: await sealToken(token),
      userJson: jsonEncode(user.toJson()),
    );
  }

  Future<(String, int)> createQrLogin() async {
    final location = await _ipLocation();
    final data = await requestAction('generate_tv_login_code', {
      'device_id': await _deviceId(),
      'location': location,
    });
    final code = (data['code'] ?? '').toString();
    if (code.isEmpty) throw AuthException(tr('二维码内容为空'));
    final expire = (data['expire_seconds'] as num?)?.toInt() ?? 300;
    return (code, expire);
  }

  Future<AuthUser?> pollQrLogin({
    required String code,
    void Function(String status)? onStatus,
  }) async {
    try {
      final data = await requestAction('poll_tv_login_status', {
        'code': code,
        'device_id': await _deviceId(),
      });
      final status = (data['status'] ?? 'pending').toString();
      onStatus?.call(status);
      if (status == 'logged_in') {
        final token = (data['token'] ?? '').toString();
        if (token.isEmpty) throw AuthException(tr('登录响应无效'));
        _token = token;
        final user = AuthNotifier.mapUser(data);
        state = AuthState(user: user);
        await _persist(token, user);
        return user;
      }
    } on AuthException catch (e) {
      if (e.code == 404 || e.code == 403) {
        onStatus?.call('invalid');
      }
    } catch (e) {
      AppLog.warn('auth', '轮询扫码登录失败: $e');
    }
    return null;
  }

  Future<String> _ipLocation() => _ipLocationInner().timeout(
    const Duration(milliseconds: 1500),
    onTimeout: () => '手表',
  );

  Future<String> _ipLocationInner() async {
    try {
      final res = await appGet(
        Uri.parse('https://ipapi.co/json/'),
      ).timeout(const Duration(milliseconds: 1200));
      if (res.statusCode == 200) {
        final body = await res
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(milliseconds: 1200));
        final j = decodeJsonMap(body);
        final parts = [
          j['city'],
          j['region'],
          j['country_name'],
        ].whereType<String>().where((s) => s.isNotEmpty).toList();
        if (parts.isNotEmpty) return parts.join(' ');
      } else {
        await res.drain<void>();
      }
    } catch (e) {
      AppLog.debug('auth', 'IP 归属地查询失败: $e');
    }
    return '手表';
  }

  Future<void> logout() async {
    await _clearLocalAuth();
    state = const AuthState();
    // 主动退出登录：清空本机网盘绑定凭据/目录选择/直链缓存（区分于会话过期：
    // 过期仅清弦予账号凭据，网盘绑定保留，重新登录后可继续使用/由云端同步）
    try {
      await CloudCredentialsStore.instance.clearAll();
    } catch (e) {
      AppLog.warn('auth', '退出登录清理网盘凭据失败: $e');
    }
  }

  void consumeSessionExpired() {
    if (state.sessionExpired) state = const AuthState();
  }

  Future<void> _clearLocalAuth() async {
    _token = null;
    try {
      await rust.authClearCredentials(dataDir: await _dataDir());
    } catch (e) {
      AppLog.warn('auth', '清除本地凭据失败: $e');
    }
  }

  /// 拉取服务端下发的腕上关于页配置（watch 平台）。
  Future<WatchAboutConfig> fetchAboutConfig() async {
    try {
      final data = await requestAction('get_about_config', {
        'platform': 'watch',
      });
      return WatchAboutConfig.fromJson(data);
    } catch (e) {
      AppLog.warn('auth', '获取关于页配置失败: $e');
      return const WatchAboutConfig();
    }
  }

  /// 拉取服务端下发的腕上端最新版本（watch 平台），无可用版本返回 null。
  Future<LatestVersion?> fetchServerUpdate() async {
    try {
      final data = await requestAction('get_latest_version', {
        'platform': 'watch',
        'device_id': await _deviceId(),
      });
      if (data['version'] == null) return null;
      return LatestVersion.fromJson(data);
    } catch (e) {
      AppLog.warn('auth', '检查服务端更新失败: $e');
      return null;
    }
  }

  /// 拉取服务端下发的兜底行为配置（config JSON + 签名）
  Future<Map<String, dynamic>> fetchFallbackModules() =>
      requestAction('get_fallback_modules', {});

  /// 兜底模块降级/熔断事件上报（fire-and-forget，失败不影响主流程）
  Future<void> reportError({
    required String errorType,
    required String errorMessage,
    String page = '',
  }) async {
    try {
      await requestAction('error', {
        'device_id': await _deviceId(),
        'platform': 'watch',
        'error_type': errorType,
        'error_message': errorMessage,
        'error_stack': '',
        'page': page,
      });
    } catch (_) {
      // 上报失败静默（诊断通道不干扰业务）
    }
  }

  /// 内测资格验证（fail-closed，供启动锁使用）：
  /// 1) 联网请求 check_beta_access 并验签（ed25519，绑定 device_id + 过期时间），
  ///    验签通过则更新本地缓存；
  /// 2) 网络失败或响应不可信（无签名/验签失败/设备不匹配/已过期）时回退本地缓存，
  ///    缓存同样经完整验签；
  /// 3) 两者皆不可用返回 null，调用方应锁定（无法验证 ≠ 放行）。
  /// 返回 (allowed, pending)。
  Future<(bool, bool)?> verifyBetaAccess() async {
    final deviceId = (await _deviceId()).trim();
    try {
      final data = await requestAction('check_beta_access', {
        'device_id': deviceId,
      });
      final parsed = await _parseSignedBetaAccess(data, deviceId);
      if (parsed != null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_betaAccessCacheKey, jsonEncode(data));
        return parsed;
      }
    } catch (e) {
      AppLog.warn('auth', '校验内测资格失败: $e');
    }
    return _readCachedBetaAccess(deviceId);
  }

  /// 解析并验签一份 check_beta_access 响应。不可信返回 null。
  Future<(bool, bool)?> _parseSignedBetaAccess(
    Map<String, dynamic> payload,
    String deviceId,
  ) async {
    final payloadDevice = (payload['device_id'] ?? '').toString().trim();
    if (payloadDevice.isEmpty || payloadDevice != deviceId) return null;
    final exp = (payload['exp'] as num?)?.toInt() ?? 0;
    if (exp <= DateTime.now().millisecondsSinceEpoch ~/ 1000) return null;
    final signature = (payload['sig'] ?? '').toString();
    if (signature.isEmpty) return null;
    final allowed = payload['allowed'] == true;
    final pending = payload['pending'] == true;
    try {
      final ok = await rust.verifyBetaAccessSignature(
        deviceId: deviceId,
        allowed: allowed,
        pending: pending,
        exp: exp,
        signature: signature,
      );
      if (ok) return (allowed, pending);
    } catch (e) {
      AppLog.warn('auth', '内测资格验签异常: $e');
    }
    return null;
  }

  Future<(bool, bool)?> _readCachedBetaAccess(String deviceId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_betaAccessCacheKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return await _parseSignedBetaAccess(
        Map<String, dynamic>.from(decoded),
        deviceId,
      );
    } catch (e) {
      AppLog.warn('auth', '读取内测资格缓存失败: $e');
      return null;
    }
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>(
  AuthNotifier.new,
);

/// 关于页致谢名单条目。
class AboutAck {
  final String name;
  final String url;
  const AboutAck({required this.name, this.url = ''});
  factory AboutAck.fromJson(Map<String, dynamic> j) => AboutAck(
    name: (j['name'] ?? '').toString(),
    url: (j['url'] ?? '').toString(),
  );
}

/// 服务端下发的腕上关于页配置
class WatchAboutConfig {
  final String officialSiteUrl;
  final bool updateEnabled;
  final String projectUrl;
  final String joinGroupUrl;
  final List<AboutAck> referenceProjects;
  final List<AboutAck> acknowledgements;
  const WatchAboutConfig({
    this.officialSiteUrl = 'https://xianyumusic.cn',
    this.updateEnabled = true,
    this.projectUrl = '',
    this.joinGroupUrl = '',
    this.referenceProjects = const [],
    this.acknowledgements = const [],
  });
  factory WatchAboutConfig.fromJson(Map<String, dynamic> j) => WatchAboutConfig(
    officialSiteUrl: (j['officialSiteUrl'] ?? 'https://xianyumusic.cn')
        .toString(),
    updateEnabled: (j['updateEnabled'] as bool?) ?? true,
    projectUrl: (j['projectUrl'] ?? '').toString(),
    joinGroupUrl: (j['joinGroupUrl'] ?? '').toString(),
    referenceProjects:
        (j['referenceProjects'] as List?)
            ?.map((e) => AboutAck.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList() ??
        const [],
    acknowledgements:
        (j['acknowledgements'] as List?)
            ?.map((e) => AboutAck.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList() ??
        const [],
  );
}

final aboutConfigProvider = FutureProvider<WatchAboutConfig>(
  (ref) => ref.read(authProvider.notifier).fetchAboutConfig(),
);

/// 服务端下发的腕上端最新版本信息。
class LatestVersion {
  final String appName;
  final String version;
  final String content;
  final String downloadUrl;
  final int fileSize;
  const LatestVersion({
    this.appName = '',
    this.version = '',
    this.content = '',
    this.downloadUrl = '',
    this.fileSize = 0,
  });

  factory LatestVersion.fromJson(Map<String, dynamic> j) => LatestVersion(
    appName: (j['app_name'] ?? j['appName'] ?? '').toString(),
    version: (j['version'] ?? '').toString(),
    content: (j['content'] ?? '').toString(),
    downloadUrl: (j['download_url'] ?? j['downloadUrl'] ?? '').toString(),
    fileSize: (j['file_size'] as num?)?.toInt() ?? 0,
  );
}
