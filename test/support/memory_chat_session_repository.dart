// 提供可控加载和保存屏障的内存会话仓库，仅用于合成持久化与界面测试。
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';

final class MemoryChatSessionRepository
    implements ChatSessionRepository, ChatSessionGuardedWrite {
  final Map<String, ChatSessionSnapshot> records = {};
  final List<ChatSessionSnapshot> writes = [];
  bool failLoad = false;
  bool failSave = false;
  bool hasUnreadableRecords = false;
  int loadAttempts = 0;
  int saveAttempts = 0;
  Future<ChatSessionsLoadResult>? loadBarrier;
  Future<void>? saveBarrier;
  Future<void> Function(ChatSessionSnapshot)? beforeSave;

  @override
  Future<ChatSessionsLoadResult> loadAll() async {
    loadAttempts++;
    if (failLoad) throw const ChatSessionFailure(ChatSessionFailureKind.load);
    return loadBarrier ??
        ChatSessionsLoadResult(
          sessions: records.values.toList(),
          hasUnreadableRecords: hasUnreadableRecords,
        );
  }

  @override
  Future<void> save(ChatSessionSnapshot snapshot) async {
    saveAttempts++;
    writes.add(snapshot);
    final barrier = saveBarrier;
    if (barrier != null) await barrier;
    await beforeSave?.call(snapshot);
    if (failSave) throw const ChatSessionFailure(ChatSessionFailureKind.save);
    final previous = records[snapshot.id];
    if (previous == null || previous.revision <= snapshot.revision) {
      records[snapshot.id] = snapshot;
    }
  }

  /// 与磁盘实现一致：租约失效或版本不衔接时拒绝，不写入。
  @override
  Future<bool> saveGuarded(
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent() || snapshot.revision != expectedRevision + 1) {
      return false;
    }
    await save(snapshot);
    return true;
  }
}
