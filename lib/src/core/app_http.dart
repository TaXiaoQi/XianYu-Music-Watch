// app_http.dart - Dart 侧统一 HTTP 出口
//
// 腕端 Dart 侧散落的 HttpClient 调用此前各自建连、自动跟随重定向，
// 不带任何 SSRF 校验。Rust 侧 (rust/src/security/ssrf.rs) 已有同款防护，
// 本文件把 Dart 侧请求收口到同一出口。
//
// 防护语义与 Rust 侧对齐：
// - 逐跳校验：手动跟随重定向，每一跳的目标 host 都重新校验
// - 默认拒绝私网/回环/链路本地地址；访问本地受信目标时由调用方
//   显式传 `allowPrivateHost: true`
// - 已知局限：校验与建连之间存在 DNS TOCTOU 窗口（与主流客户端一致；
//   Rust 侧用 DNS pinning 收得更紧）

import 'dart:async';
import 'dart:convert';
import 'dart:io';

HttpClient _newClient() => HttpClient()
  ..connectionTimeout = const Duration(seconds: 12)
  ..autoUncompress = true;

HttpClient _clientInstance = _newClient();

/// 共享客户端：复用连接池，避免每请求重建。
HttpClient get sharedHttpClient => _clientInstance;

/// 归一化 URL host：去空白/大小写、去 IPv6 方括号与 zone id、去末尾根点。
String normalizeHost(String host) {
  var h = host.trim().toLowerCase();
  if (h.startsWith('[') && h.endsWith(']')) {
    h = h.substring(1, h.length - 1);
  }
  final zone = h.indexOf('%');
  if (zone > 0) h = h.substring(0, zone);
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  return h;
}

bool _isPrivateV4(List<int> b) {
  if (b.length != 4) return false;
  final o0 = b[0], o1 = b[1];
  if (o0 == 0 || o0 == 10 || o0 == 127) return true;
  if (o0 == 100 && o1 >= 64 && o1 <= 127) return true; // CGNAT
  if (o0 == 169 && o1 == 254) return true; // 链路本地
  if (o0 == 172 && o1 >= 16 && o1 <= 31) return true;
  if (o0 == 192 && o1 == 168) return true;
  if (o0 == 198 && (o1 == 18 || o1 == 19)) return true; // benchmarking
  if (o0 >= 224) return true; // 组播/保留/广播
  return false;
}

bool _isPrivateV6(List<int> b) {
  if (b.length != 16) return false;
  // IPv4-mapped ::ffff:a.b.c.d 与 IPv4-compatible ::a.b.c.d
  final first10Zero = b.sublist(0, 10).every((x) => x == 0);
  if (first10Zero && b[10] == 0xff && b[11] == 0xff) {
    return _isPrivateV4(b.sublist(12));
  }
  // :: 与 ::1
  if (b.sublist(0, 15).every((x) => x == 0)) return true;
  // fc00::/7 唯一本地地址
  if ((b[0] & 0xfe) == 0xfc) return true;
  // fe80::/10 链路本地
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return true;
  // fec0::/10 已废弃站点本地
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0xc0) return true;
  // ff00::/8 组播
  if (b[0] == 0xff) return true;
  return false;
}

/// 判定一个已解析 IP 是否属于私网/回环/链路本地/保留地址。
bool isPrivateAddress(InternetAddress address) {
  final raw = address.rawAddress;
  if (raw.length == 4) return _isPrivateV4(raw);
  if (raw.length == 16) return _isPrivateV6(raw);
  return address.isLoopback || address.isLinkLocal;
}

/// 是否私网/回环/链路本地地址（IP 字面量直接判定；域名返回 false，
/// 域名的私网判定走 DNS 解析，见 [hostResolvesPrivate]）。
bool isPrivateHost(String host) {
  final h = normalizeHost(host);
  if (h.isEmpty) return true;
  if (h == 'localhost' || h.endsWith('.localhost')) return true;
  final literal = InternetAddress.tryParse(h);
  if (literal != null) return isPrivateAddress(literal);
  return false; // 域名：由 DNS 解析结果判定
}

/// 解析域名并检查是否解析到私网/回环地址。
Future<bool> hostResolvesPrivate(String host) async {
  final h = normalizeHost(host);
  try {
    final addrs = await InternetAddress.lookup(h);
    for (final a in addrs) {
      if (isPrivateAddress(a)) return true;
    }
    return false;
  } on SocketException {
    return false; // 解析失败交给后续连接报错
  }
}

/// 校验单跳目标；[allowPrivateHost] 为 true 时跳过私网校验
/// （本地受信链路专用）。
Future<void> validateHop(Uri uri, bool allowPrivateHost) async {
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw HttpException('不支持的协议: ${uri.scheme}', uri: uri);
  }
  if (allowPrivateHost) return;
  final host = normalizeHost(uri.host);
  if (isPrivateHost(host)) {
    throw HttpException('拒绝访问私网地址: $host', uri: uri);
  }
  final literal = InternetAddress.tryParse(host);
  if (literal == null && await hostResolvesPrivate(host)) {
    throw HttpException('拒绝解析到私网的域名: $host', uri: uri);
  }
}

/// 统一 HTTP 请求入口：逐跳 SSRF 校验 + 手动跟随重定向。
///
/// - [method] GET/POST/HEAD 等
/// - [headers] 逐跳都携带（不自动透传 Cookie 到跳转目标域，避免凭据外漏）
/// - [bodyBytes]/[body] 二选一；重定向方法降级语义与 dart:io 默认一致
/// - [allowPrivateHost] 允许私网目标（本地受信链路专用）
/// - [maxRedirects] 重定向上限，超限抛 HttpException
///
/// 返回最终（非 3xx）响应；响应体由调用方负责消费/关闭。
Future<HttpClientResponse> appRequest(
  String method,
  Uri uri, {
  Map<String, String>? headers,
  List<int>? bodyBytes,
  String? body,
  bool allowPrivateHost = false,
  int maxRedirects = 5,
  HttpClient? client,
}) async {
  var current = uri;
  var m = method.toUpperCase();
  final http = client ?? sharedHttpClient;
  var hopHeaders = headers == null
      ? const <String, String>{}
      : Map<String, String>.from(headers);
  for (var hop = 0; hop <= maxRedirects; hop++) {
    await validateHop(current, allowPrivateHost);
    final req = (await http.openUrl(m, current))
      ..followRedirects = false
      ..maxRedirects = 0;
    hopHeaders.forEach(req.headers.set);
    if (bodyBytes != null) {
      req.add(bodyBytes);
    } else if (body != null) {
      req.add(utf8.encode(body));
    }
    final resp = await req.close();
    final status = resp.statusCode;
    if (status >= 300 && status < 400) {
      final loc = resp.headers.value(HttpHeaders.locationHeader);
      await resp.drain<void>();
      if (loc == null || loc.isEmpty) {
        throw HttpException('重定向缺少 Location: $current', uri: current);
      }
      if (hop == maxRedirects) {
        throw HttpException('重定向次数超限: $current', uri: current);
      }
      // 303 / 302(非 GET) 按惯例降级为 GET；307/308 保持方法
      if (status == 303 || (status == 302 && m != 'GET')) {
        m = 'GET';
        bodyBytes = null;
        body = null;
      }
      final next = current.resolve(loc);
      final originChanged = !_sameOrigin(current, next);
      final downgrade = current.scheme == 'https' && next.scheme != 'https';
      // 跨源/降级不转发请求体（307/308 保留方法时会携带凭据/表单）
      if (originChanged &&
          (bodyBytes != null || body != null) &&
          m != 'GET' &&
          m != 'HEAD') {
        throw HttpException('拒绝跨域重定向携带请求体: $next', uri: next);
      }
      // 跨源或 HTTPS→HTTP 降级只保留非敏感协商头，丢弃 Cookie /
      // Authorization / 自定义签名头，避免凭据外漏。
      if (originChanged || downgrade) {
        hopHeaders = _safeRedirectHeaders(hopHeaders);
      }
      current = next;
      continue;
    }
    return resp;
  }
  throw HttpException('请求未完成: $uri', uri: current);
}

bool _sameOrigin(Uri a, Uri b) =>
    a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
    a.host.toLowerCase() == b.host.toLowerCase() &&
    a.port == b.port;

const Set<String> _redirectSafeHeaders = {
  'user-agent',
  'accept',
  'accept-language',
};

Map<String, String> _safeRedirectHeaders(Map<String, String> source) => {
  for (final e in source.entries)
    if (_redirectSafeHeaders.contains(e.key.toLowerCase())) e.key: e.value,
};

/// 便捷 GET：内容下载场景（公网资源），默认拒绝私网目标。
Future<HttpClientResponse> appGet(
  Uri uri, {
  Map<String, String>? headers,
  bool allowPrivateHost = false,
  int maxRedirects = 5,
}) => appRequest(
  'GET',
  uri,
  headers: headers,
  allowPrivateHost: allowPrivateHost,
  maxRedirects: maxRedirects,
);
