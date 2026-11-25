// 定义角色卡导出的完成、取消与可恢复失败类型，不携带路径或底层错误。
enum CharacterExportResult { saved, cancelled }

enum CharacterExportIssue {
  unsupportedSource,
  missingSource,
  unreadableSource,
  invalidCard,
  tooLarge,
  unavailable,
  busy,
  saveFailed,
}

final class CharacterExportException implements Exception {
  const CharacterExportException(this.issue);

  final CharacterExportIssue issue;
}
