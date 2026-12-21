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

/// 在共享写入队列中创建新会话，并在原子发布前检查租约及目标不存在。
abstract interface class ChatSessionGuardedCreate {
  Future<bool> createGuarded(
    ChatSessionSnapshot snapshot, {
    required bool Function() isCurrent,
  });
}

/// 在会话写入队列中仅恢复不存在的目标；目标已存在则返回 false，不写入。
abstract interface class ChatSessionRestore {
  Future<bool> restoreIfAbsent(ChatSessionSnapshot snapshot);
}

/// Optional capability; in-memory read/write-only adapters need not delete.
abstract interface class ChatSessionDeletion {
  Future<void> delete(
    ChatSessionSnapshot snapshot, {
    required int savedRevision,
  });
}
