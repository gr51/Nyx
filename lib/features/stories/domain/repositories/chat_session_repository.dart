// 声明会话快照的读取与保存契约，并兼容导出存储结果类型。
import '../models/chat_session_snapshot.dart';
import '../models/chat_sessions_load_result.dart';

export '../models/chat_session_failure.dart';
export '../models/chat_sessions_load_result.dart';

abstract interface class ChatSessionRepository {
  Future<ChatSessionsLoadResult> loadAll();
  Future<void> save(ChatSessionSnapshot snapshot);
}

/// Optional capability; in-memory read/write-only adapters need not delete.
abstract interface class ChatSessionDeletion {
  Future<void> delete(ChatSessionSnapshot snapshot, {required int savedRevision});
}
