// 描述导入外部资源文件时可能遇到的问题，供界面给出简短原因。

enum ResourceImportIssue {
  /// The file could not be read or is not JSON text.
  unreadable,

  /// Valid JSON, but not the kind of resource asked for.
  unrecognized,

  /// More items or text than the resource may hold.
  tooLarge,
}

final class ResourceImportException implements Exception {
  const ResourceImportException(this.issue);
  final ResourceImportIssue issue;
}
