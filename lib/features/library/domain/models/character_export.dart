// 定义角色卡导出格式、结果与可恢复失败类型，不携带路径或底层错误。
enum CharacterExportFormat { json, png, charx }

enum CharacterExportResult { saved, cancelled }

enum CharacterExportIssue {
  unsupportedSource,
  unsupportedFormat,
  missingSource,
  unreadableSource,
  invalidCard,
  missingPortrait,
  unreadablePortrait,
  invalidPortrait,
  unsupportedResources,
  tooLarge,
  unavailable,
  busy,
  saveFailed,
}

final class CharacterExportException implements Exception {
  const CharacterExportException(this.issue);

  final CharacterExportIssue issue;
}
