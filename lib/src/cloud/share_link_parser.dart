import 'dart:convert';

import 'package:xianyu_client_shared/share_link_parser.dart';

import '../core/json_parse.dart';
import '../rust/api.dart' as frb;

export 'package:xianyu_client_shared/share_link_parser.dart';

/// 按域名/路径正则逐盘匹配；未识别返回 null。
/// Rust（Core parse_share_url）优先，失败/未识别回退共享 Dart 实现。
ShareLinkInfo? parseUrlToProvider(String raw) {
  try {
    final json = frb.parseShareLink(raw: raw);
    if (json != null) {
      final obj = jsonDecode(json);
      if (obj is Map && obj['providerId'] is String && obj['shareId'] != null) {
        return ShareLinkInfo(
          providerId: jsonString(obj['providerId']),
          shareId: obj['shareId']?.toString() ?? '',
          passcode: obj['passcode']?.toString(),
          url: obj['url']?.toString() ?? raw.trim(),
        );
      }
    }
    return parseShareLinkLocal(raw);
  } catch (_) {
    // 兜底：Rust 未初始化/调用失败时走共享 Dart 正则
    return parseShareLinkLocal(raw);
  }
}
