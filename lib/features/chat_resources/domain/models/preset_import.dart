// 描述导入外部预设文件时可能遇到的问题，供界面给出简短原因。

enum PresetImportIssue {
  /// The file could not be read or is not JSON text.
  unreadable,

  /// Valid JSON, but not a chat completion preset.
  notPreset,

  /// More prompts or text than a preset may hold.
  tooLarge,
}

final class PresetImportException implements Exception {
  const PresetImportException(this.issue);
  final PresetImportIssue issue;
}
