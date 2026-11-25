// 定义聊天文件交换结果与安全错误码，不携带路径或正文。
enum ChatTransferResult { saved, cancelled, stale }
enum ChatTransferIssue { unreadable, malformed, unsupported, tooLarge, save, stale, unavailable, busy }
final class ChatTransferFailure implements Exception {
  const ChatTransferFailure(this.issue);
  final ChatTransferIssue issue;
}
