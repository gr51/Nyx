// 收集凭据及常见鉴权编码形式，阻止其通过导出字段或模型目录回显。
abstract final class ModelCredentialGuard {
  static Set<String> variants(Iterable<String> credentials) {
    final result = <String>{};
    for (final credential in credentials) {
      if (credential.isEmpty) continue;
      result.add(credential);
      final authorization = RegExp(
        r'^(?:Bearer|Basic)\s+(\S+)$',
        caseSensitive: false,
      ).firstMatch(credential.trim());
      if (authorization != null) result.add(authorization.group(1)!);
    }
    for (final value in result.toList()) {
      result.add(Uri.encodeComponent(value));
    }
    return result;
  }
}
