// 表示可读取的历史会话及仍留在磁盘上的不可读记录警告。
import 'chat_session_snapshot.dart';

final class ChatSessionsLoadResult {
  ChatSessionsLoadResult({
    required List<ChatSessionSnapshot> sessions,
    this.hasUnreadableRecords = false,
  }) : sessions = List<ChatSessionSnapshot>.unmodifiable(sessions);

  final List<ChatSessionSnapshot> sessions;
  final bool hasUnreadableRecords;
}
