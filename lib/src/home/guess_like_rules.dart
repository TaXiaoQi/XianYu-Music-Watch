/// 推荐纯规则宿主薄适配：默认调用 Core Rust `recommend_match`（FRB 同步绑定单一实现），
/// 支持测试/预热阶段注入替身以免依赖 native 库。
library;

import 'dart:convert';

import '../rust/api.dart' as frb;

typedef RecommendExtractReleaseTsFn = int Function(String rawJson);

RecommendExtractReleaseTsFn? _extractReleaseTsHook;

/// 注入测试替身（幂等覆盖非空参数）；未注入时调用 Core FRB 绑定。
void bindRecommendRulesBridge({RecommendExtractReleaseTsFn? extractReleaseTs}) {
  if (extractReleaseTs != null) _extractReleaseTsHook = extractReleaseTs;
}

/// 解释单条原始条目的发行时间：返回 UTC 秒级时间戳，无法解析返回 0。
int extractReleaseTimestamp(Object? raw) {
  if (raw is! Map) return 0;
  final json = jsonEncode(raw);
  final hook = _extractReleaseTsHook;
  if (hook != null) return hook(json);
  return frb.recommendExtractReleaseTs(rawJson: json).toInt();
}
