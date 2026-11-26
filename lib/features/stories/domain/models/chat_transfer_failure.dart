// 定义聊天文件交换结果、安全错误码和可选物理行号，不携带路径或正文。
enum ChatTransferResult { saved, cancelled, stale }
enum ChatTransferIssue { unreadable, malformed, unsupported, tooLarge, save, stale, unavailable, busy }
final class ChatTransferFailure implements Exception {
  const ChatTransferFailure(this.issue, {this.lineNumber});
  final ChatTransferIssue issue;

  /// One-based physical JSONL line, including blank lines; null for file errors.
  final int? lineNumber;

  @override
  String toString() => 'ChatTransferFailure(${issue.name}, line: $lineNumber)';
}
