// 外部链接 / 云端中继地址安全校验（对应规范：launchUrl 仅允许 http/https 且有 host）。
//
// - [parseSafeExternalUri]：交给系统浏览器/外部应用打开的链接白名单校验；
// - [isTrustedCloudRelayUri]：联动 cloudBind 下发的云中继地址必须为 wss 且
//   与当前认证后端同主机，避免把登录 token 发往任意 WebSocket。

/// 解析并校验可交给 `launchUrl` 的外部 URL；不合规返回 null。
///
/// 仅允许 `http` / `https`，必须有非空 host，且不允许内嵌 userInfo
/// （防 `https://trusted@evil` 形式混淆）或控制字符。
Uri? parseSafeExternalUri(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  for (final code in text.codeUnits) {
    if (code < 0x20 || code == 0x7f) return null;
  }
  final uri = Uri.tryParse(text);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  if (uri.userInfo.isNotEmpty) return null;
  return uri;
}

/// 从认证后端地址提取受信任的云中继主机；非法/缺省回落官方后端主机。
String trustedRelayHostOf(String authBaseUrl) {
  const fallback = 'api.xianyumusic.cn';
  final uri = Uri.tryParse(authBaseUrl.trim());
  if (uri == null || uri.host.isEmpty) return fallback;
  if (uri.scheme != 'https' && uri.scheme != 'http') return fallback;
  return uri.host.toLowerCase();
}

/// 判断 cloudBind 下发的云中继 URL 是否可信。
///
/// 要求：`wss://`、无 userInfo、host 等于 [trustedHost]（大小写不敏感）。
/// 端口若显式指定必须与认证后端端口一致（默认 443）。
bool isTrustedCloudRelayUri(
  Uri uri, {
  required String trustedHost,
  int trustedPort = 443,
}) {
  if (uri.scheme.toLowerCase() != 'wss') return false;
  if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return false;
  if (uri.host.toLowerCase() != trustedHost.toLowerCase()) return false;
  final port = uri.hasPort ? uri.port : 443;
  return port == trustedPort;
}
