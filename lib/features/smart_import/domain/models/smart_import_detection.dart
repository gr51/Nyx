// 定义按内容识别的文件种类及未知容器原因，不携带原始文件内容。
enum SmartImportKind {
  character,
  preset,
  worldbook,
  regex,
  quickPhrase,
  resourceBundle,
  chatHistory,
  plugin,
  tavernHelperScript,
  modelConfiguration,
  unknown,
}

enum SmartImportUnknownReason { unrecognized, pngWithoutCard, unrelatedZip }

final class SmartImportDetection {
  const SmartImportDetection(this.kind, {this.unknownReason});

  final SmartImportKind kind;
  final SmartImportUnknownReason? unknownReason;

  bool get canImport => switch (kind) {
    SmartImportKind.character || SmartImportKind.preset ||
    SmartImportKind.worldbook || SmartImportKind.regex ||
    SmartImportKind.quickPhrase || SmartImportKind.resourceBundle => true,
    SmartImportKind.chatHistory || SmartImportKind.plugin ||
    SmartImportKind.tavernHelperScript ||
    SmartImportKind.modelConfiguration || SmartImportKind.unknown => false,
  };
}

enum SmartImportIssue { unreadable, tooLarge, unsupported, pngWithoutCard, unrelatedZip }

final class SmartImportException implements Exception {
  const SmartImportException(this.issue);
  final SmartImportIssue issue;
}
