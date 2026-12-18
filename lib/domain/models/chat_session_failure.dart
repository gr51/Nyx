// 定义不携带路径、聊天正文或底层异常的会话存储失败。
enum ChatSessionFailureKind { load, save, invalidRecord, tooLarge, delete }

final class ChatSessionFailure implements Exception {
  const ChatSessionFailure(this.kind);

  final ChatSessionFailureKind kind;

  @override
  String toString() => 'ChatSessionFailure(${kind.name})';
}
