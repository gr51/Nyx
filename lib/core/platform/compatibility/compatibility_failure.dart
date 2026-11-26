// 定义离线兼容原型的有界失败分类，避免异常携带正文或资源地址。
enum CompatibilityIssue { invalidInput, inputTooLarge, unavailable, busy, failed }

final class CompatibilityException implements Exception {
  const CompatibilityException(this.issue);

  final CompatibilityIssue issue;

  @override
  String toString() => 'CompatibilityException(${issue.name}, <redacted>)';
}
