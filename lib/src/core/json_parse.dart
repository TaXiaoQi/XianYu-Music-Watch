import 'dart:convert';

/// 统一的 JSON 解码/解析入口。
///
/// 腕上端与 Rust Core、云同步接口之间大量以 JSON 字符串交换数据。直接
/// `jsonDecode(...) as Map<String, dynamic>` 在字段类型异常时只会抛出
/// 难以定位的 `TypeError`；这里集中做形态校验并给出带 [label] 的
/// [FormatException]，同时把 `Map<dynamic, dynamic>` 安全归一化为字符串键。

/// 解码一段 JSON 文本并断言顶层是对象。
Map<String, dynamic> decodeJsonMap(String source, {String label = 'JSON'}) =>
    asJsonMap(jsonDecode(source), label: label);

/// 解码一段 JSON 文本并断言顶层是数组。
List<dynamic> decodeJsonList(String source, {String label = 'JSON'}) =>
    asJsonList(jsonDecode(source), label: label);

/// 将已解码的值断言为 JSON 对象，必要时转换字符串键。
Map<String, dynamic> asJsonMap(Object? value, {String label = 'JSON'}) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  throw FormatException('$label: JSON object expected');
}

/// 可空版本：非 Map 返回 null，供可选 JSON 字段安全读取。
Map<String, dynamic>? asJsonMapOrNull(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

/// 将已解码的值断言为 JSON 数组。
List<dynamic> asJsonList(Object? value, {String label = 'JSON'}) {
  if (value is List) return value;
  throw FormatException('$label: JSON array expected');
}

/// 安全读取字符串字段；null 返回 [fallback]，其他类型转字符串。
String jsonString(Object? value, {String fallback = ''}) =>
    value == null ? fallback : value.toString();

/// 安全读取整数字段；支持 num 与数字字符串，失败返回 [fallback]。
int jsonInt(Object? value, {int fallback = 0}) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

/// 安全读取浮点字段；支持 num 与数字字符串，失败返回 [fallback]。
double jsonDouble(Object? value, {double fallback = 0}) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim()) ?? fallback;
  return fallback;
}

/// 安全读取布尔字段；只有明确的 true / 1 / "true" 视为 true。
bool jsonBool(Object? value, {bool fallback = false}) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final v = value.trim().toLowerCase();
    if (v == 'true' || v == '1') return true;
    if (v == 'false' || v == '0') return false;
  }
  return fallback;
}
