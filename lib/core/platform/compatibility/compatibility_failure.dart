// 定义有界文档失败分类和用户可处理诊断，不携带正文或资源细节。
// 定义离线兼容面的失败分类和有界文档诊断，不携带正文、变量或凭据。
enum CompatibilityIssue {
  invalidInput,
  inputTooLarge,
  unavailable,
  busy,
  failed,
  rendererGone,
}

enum CompatibilityDocumentIssue {
  missingResource,
  unsupportedDocument,
  layoutOverflow,
  loadFailed,
  scriptFailed,
}

final class CompatibilityDiagnostic {
  const CompatibilityDiagnostic({required this.messageId, required this.issue});

  final String messageId;
  final CompatibilityDocumentIssue issue;

  String get label => switch (issue) {
    CompatibilityDocumentIssue.missingResource => '缺少离线资源',
    CompatibilityDocumentIssue.unsupportedDocument => '此文档需要暂不支持的脚本或嵌套页面',
    CompatibilityDocumentIssue.layoutOverflow => '此文档超出可显示范围',
    CompatibilityDocumentIssue.loadFailed => '卡片文档加载失败',
    CompatibilityDocumentIssue.scriptFailed => '卡片脚本未能完成，可返回正文或停止脚本。',
  };
}

final class CompatibilityException implements Exception {
  const CompatibilityException(this.issue);

  final CompatibilityIssue issue;

  @override
  String toString() => 'CompatibilityException(${issue.name}, <redacted>)';
}
