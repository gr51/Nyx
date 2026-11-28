// 声明会话快照的读取与保存契约，并兼容导出存储结果类型。
import '../models/chat_session_snapshot.dart';
import '../models/chat_sessions_load_result.dart';

export '../models/chat_session_failure.dart';
export '../models/chat_sessions_load_result.dart';

abstract interface class ChatSessionRepository {
  Future<ChatSessionsLoadResult> loadAll();
  Future<void> save(ChatSessionSnapshot snapshot);
}

/// Optional owner transaction for untrusted renderer edits. Uses the same queue
/// as ordinary saves, checks disk CAS, and checks the lease immediately before
/// admitting atomic publication. An already admitted OS rename cannot be undone.
abstract interface class ChatSessionGuardedWrite {
  Future<bool> saveGuarded(
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool Function() isCurrent,
  });
}

/// Optional capability; in-memory read/write-only adapters need not delete.
abstract interface class ChatSessionDeletion {
  Future<void> delete(
    ChatSessionSnapshot snapshot, {
    required int savedRevision,
  });
}
