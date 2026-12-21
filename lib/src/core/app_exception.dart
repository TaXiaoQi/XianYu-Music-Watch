/// 应用层统一异常类型。
///
/// 业务层/UI 层不再直接 `throw String` 或混用 `Exception`，而是抛出携带
/// 用户可读消息、可选错误码与原始原因的 [AppException]；UI 出口统一通过
/// `localizeError` 本地化，避免把异常类型前缀暴露给用户。
class AppException implements Exception {
  /// 创建应用异常。
  const AppException(this.message, {this.code, this.cause});

  /// 用户可读消息（中文源文案或英文词典 key）。
  final String message;

  /// 可选稳定错误码，便于日志定位与调用方分支判断。
  final String? code;

  /// 原始异常/错误，仅用于日志与诊断，不直接展示给用户。
  final Object? cause;

  @override
  String toString() => message;
}
