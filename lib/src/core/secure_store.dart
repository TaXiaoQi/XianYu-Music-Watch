// 平台安全存储（Android Keystore / iOS Keychain / 鸿蒙 HUKS）轻封装。
// 敏感凭据（登录 token 加密密钥）不再明文落盘：
// 三平台均走真安全存储——鸿蒙由 vendored 插件
// third_party/flutter_secure_storage_ohos 提供原生实现（官方主包经同名
// MethodChannel 直连）；仅在安全存储不可用（插件缺失等异常场景）时
// 回退 SharedPreferences 同名键（安全等级降为混淆）。

import 'dart:convert';

import 'package:encrypt/encrypt.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'application_logger.dart';

/// 安全存储轻封装（安全存储不可用时回退 SharedPreferences）。
class SecureStore {
  SecureStore._();

  static const _storage = FlutterSecureStorage();

  /// 读取。安全存储不可用时回退 SharedPreferences 同名键。
  ///
  /// [legacyPrefsKey] 非空时执行一次性迁移：读取旧键值写入安全存储后
  /// 删除旧键（仅安全存储可用时执行）。
  static Future<String?> read(String key, {String? legacyPrefsKey}) async {
    try {
      final value = await _storage.read(key: key);
      if (value != null) return value;
    } catch (e) {
      AppLog.debug('secure', '安全存储读取失败，回退本地偏好存储: $e');
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(key);
    }
    if (legacyPrefsKey != null) {
      final prefs = await SharedPreferences.getInstance();
      final legacy = prefs.getString(legacyPrefsKey);
      if (legacy != null && legacy.isNotEmpty) {
        try {
          await _storage.write(key: key, value: legacy);
          await prefs.remove(legacyPrefsKey);
        } catch (e) {
          AppLog.debug('secure', '旧凭据迁移至安全存储失败: $e');
          return legacy;
        }
      }
      return legacy;
    }
    return null;
  }

  /// 写入。安全存储不可用时回退 SharedPreferences 同名键。
  static Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (e) {
      AppLog.debug('secure', '安全存储不可用，回退本地偏好存储: $e');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    }
  }

  /// 删除（同时清理安全存储与回退/旧键位置）。
  static Future<void> delete(String key, {String? legacyPrefsKey}) async {
    try {
      await _storage.delete(key: key);
    } catch (e) {
      AppLog.debug('secure', '安全存储删除失败（继续清理回退副本）: $e');
    }
    // 安全存储缺失时 write 会回退写 SharedPreferences 同名键，删除必须同步
    // 清掉回退副本，否则敏感数据残留（logout 清理网盘凭据依赖此行为）
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(key);
      if (legacyPrefsKey != null && legacyPrefsKey != key) {
        await prefs.remove(legacyPrefsKey);
      }
    } catch (e) {
      AppLog.debug('secure', '清理回退凭据副本失败: $e');
    }
  }
}

// ── 登录 token 加密落盘 ─────────────────────────────────
//
// Rust 侧凭据文件（auth-token.txt）里不再存明文 token：写入前先以
// 安全存储保管的 AES-256 密钥加密（`xy2:<iv>:<密文+tag>` 认证加密格式），
// 密钥在 Keystore/Keychain 中，文件泄露无法直接还原 token。
// 读取兼容历史 `xy1:<iv>:<密文>`（AES-256-CBC 无认证）与更早明文。

/// 历史本地密封前缀：AES-256-CBC（无认证），仅用于读取旧数据。
const String kLegacyTokenSealPrefix = 'xy1:';

/// 现行本地密封前缀：AES-256-GCM（认证加密）。
const String kTokenSealPrefix = 'xy2:';

const String _kTokenAesKey = 'xianyu.auth.token_aes_key.v1';

/// 是否已是密封串（现行 GCM 或历史 CBC 格式）。
bool isSealedText(String stored) =>
    stored.startsWith(kTokenSealPrefix) ||
    stored.startsWith(kLegacyTokenSealPrefix);

/// 以 [key] 做 AES-256-GCM 认证加密，返回 `xy2:<iv>:<密文+tag>`。
String sealTextWithKey(String plain, Key key) {
  final iv = IV.fromSecureRandom(12);
  final encrypter = Encrypter(AES(key, mode: AESMode.gcm));
  final cipher = encrypter.encryptBytes(utf8.encode(plain), iv: iv);
  return '$kTokenSealPrefix${iv.base64}:${cipher.base64}';
}

/// 解开 `xy2:`（GCM）或 `xy1:`（历史 CBC）密文；格式/认证失败返回 null。
String? unsealTextWithKey(String stored, Key key) {
  try {
    final String prefix;
    if (stored.startsWith(kTokenSealPrefix)) {
      prefix = kTokenSealPrefix;
    } else if (stored.startsWith(kLegacyTokenSealPrefix)) {
      prefix = kLegacyTokenSealPrefix;
    } else {
      return null;
    }
    final parts = stored.substring(prefix.length).split(':');
    if (parts.length != 2) return null;
    final mode = prefix == kTokenSealPrefix ? AESMode.gcm : AESMode.cbc;
    final encrypter = Encrypter(AES(key, mode: mode));
    return encrypter.decrypt(
      Encrypted.fromBase64(parts[1]),
      iv: IV.fromBase64(parts[0]),
    );
  } catch (e) {
    AppLog.debug('secure', '密文解密/认证失败（密钥丢失或数据损坏）: $e');
    return null;
  }
}

/// 加密 token，返回 `xy2:<iv>:<密文+tag>`。
Future<String> sealToken(String plain) async =>
    sealTextWithKey(plain, await _loadTokenAesKey());

/// 解开 [sealToken] 的密文。
///
/// - 无 `xy1:`/`xy2:` 前缀：旧版明文 token，原样返回（调用方负责重新加密迁移）。
/// - 前缀格式但解密失败（密钥丢失/密文损坏/被篡改）：记录告警并返回 null。
Future<String?> unsealToken(String stored) async {
  if (!isSealedText(stored)) return stored;
  final plain = unsealTextWithKey(stored, await _loadTokenAesKey());
  if (plain == null) {
    AppLog.warn('secure', 'token 密文解密/认证失败（密钥丢失或数据损坏）');
  }
  return plain;
}

Key? _tokenKey;
Future<Key>? _tokenKeyLoading;

Future<Key> _loadTokenAesKey() {
  final cached = _tokenKey;
  if (cached != null) return Future<Key>.value(cached);
  final loading = _tokenKeyLoading;
  if (loading != null) return loading;
  final f = _loadTokenAesKeyInner();
  _tokenKeyLoading = f;
  return f.whenComplete(() {
    if (identical(_tokenKeyLoading, f)) _tokenKeyLoading = null;
  });
}

Future<Key> _loadTokenAesKeyInner() async {
  final stored = await SecureStore.read(_kTokenAesKey);
  if (stored != null && stored.isNotEmpty) {
    return _tokenKey = Key.fromBase64(stored);
  }
  final key = Key.fromSecureRandom(32);
  await SecureStore.write(_kTokenAesKey, key.base64);
  return _tokenKey = key;
}
