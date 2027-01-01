// 定义有界文档失败分类和用户可处理诊断，不携带正文或资源细节。
// 定义离线兼容面的失败分类和有界文档诊断，不携带正文、变量或凭据。
enum SandboxIssue {
  invalidInput,
  inputTooLarge,
  unavailable,
  busy,
  failed,
  rendererGone,
}

enum SandboxDocumentIssue {
  missingResource,
  unsupportedDocument,
  layoutOverflow,
  loadFailed,
  scriptFailed,
}

final class SandboxDiagnostic {
  const SandboxDiagnostic({required this.messageId, required this.issue});

  final String messageId;
  final SandboxDocumentIssue issue;

  String get label => switch (issue) {
    SandboxDocumentIssue.missingResource => '缺少离线资源',
    SandboxDocumentIssue.unsupportedDocument => '此文档需要暂不支持的脚本或嵌套页面',
    SandboxDocumentIssue.layoutOverflow => '此文档超出可显示范围',
    SandboxDocumentIssue.loadFailed => '卡片文档加载失败',
    SandboxDocumentIssue.scriptFailed => '卡片脚本未能完成，可返回正文或停止脚本。',
  };
}

final class SandboxException implements Exception {
  const SandboxException(this.issue);

  final SandboxIssue issue;

  @override
  String toString() => 'SandboxException(${issue.name}, <redacted>)';
}
