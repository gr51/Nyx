// 声明会话持久 operation 仓库契约，支持按幂等键登记、状态流转与待恢复项查询。
import '../models/session_operation.dart';

abstract interface class SessionOperationRepository {
  Future<SessionOperationLog> loadLog(String sessionId);

  /// 按 idempotencyKey 幂等登记；已存在时返回既有记录与 alreadyExists=true。
  Future<({SessionOperation operation, bool alreadyExists})> enqueue(
    SessionOperation operation,
  );

  /// 更新指定操作的状态、重试次数或错误信息。
  Future<SessionOperation?> updateStatus({
    required String sessionId,
    required String operationId,
    required SessionOperationStatus status,
    int? attempt,
    String? errorMessage,
    bool clearError = false,
  });

  Future<SessionOperation?> updatePayload({
    required String sessionId,
    required String operationId,
    required Map<String, Object?> payload,
  });

  /// 将与最新分支/swipe 不匹配的未完成操作批量标为 stale。
  Future<int> markStaleExcept({
    required String sessionId,
    required String liveBranchKey,
    required int liveSessionRevision,
    required String? liveTurnId,
    required int? liveSwipeIndex,
    Set<String> liveMvuSettledBranchKeys = const {},
  });

  /// 返回指定会话尚未完成的待恢复操作（pending / running）。
  Future<List<SessionOperation>> loadRecoverable(String sessionId);

  /// 清理会话的所有持久操作记录（例如删除会话时）。
  Future<void> deleteSession(String sessionId);
}
