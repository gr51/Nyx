// 协调会话回复后的持久化 operation：统一 MVU 事务、规则、摘要、索引、生图与地图同步的幂等与过期校验。
import 'dart:async';

import 'package:crypto/crypto.dart';
import 'dart:convert';

import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/models/session_operation.dart';
import '../../domain/repositories/session_operation_repository.dart';

/// 根据当前会话的完整回合序列与各回合选中 swipe 计算确定性分支指纹。
String computeSessionBranchKey(ChatSession session) {
  final buffer = StringBuffer(session.id);
  for (final turn in session.turns) {
    if (turn.status != ChatTurnStatus.complete) continue;
    buffer
      ..write('|')
      ..write(turn.id)
      ..write(':')
      ..write(turn.selectedReply);
  }
  return sha1.convert(utf8.encode(buffer.toString())).toString().substring(0, 16);
}

/// 单次持久 operation 的执行结果。
enum SessionOperationOutcome { executed, deduplicated, stale, failed }

final class SessionOperationCoordinator {
  SessionOperationCoordinator({
    required this.repository,
    required this.currentSession,
  });

  final SessionOperationRepository? repository;
  final ChatSession? Function() currentSession;
  int _sequence = 0;

  /// 将当前会话的最新完成回合封装为绑定上下文，若无完成回合返回 null。
  ({String branchKey, int revision, String turnId, int swipeIndex})?
  _bindingFor(ChatSession session, {ChatTurn? turn}) {
    final target = turn ?? _latestCompleteTurn(session);
    if (target == null) return null;
    return (
      branchKey: computeSessionBranchKey(session),
      revision: session.revision,
      turnId: target.id,
      swipeIndex: target.selectedReply,
    );
  }

  static ChatTurn? _latestCompleteTurn(ChatSession session) {
    for (final item in session.turns.reversed) {
      if (item.status == ChatTurnStatus.complete) return item;
    }
    return null;
  }

  /// 按幂等键执行一个持久化后处理 operation；若已执行过则跳过，若分支/swipe 已过期则标记 stale 并拒绝。
  Future<SessionOperationOutcome> run({
    required ChatSession session,
    required ChatTurn turn,
    required SessionOperationKind kind,
    required Future<void> Function() action,
    String scopeSuffix = '',
    Map<String, Object?> payload = const {},
    bool allowNewerRevision = true,
  }) async {
    final repo = repository;
    final binding = _bindingFor(session, turn: turn);
    if (binding == null) return SessionOperationOutcome.stale;
    if (repo == null) {
      try {
        await action();
        return SessionOperationOutcome.executed;
      } catch (_) {
        return SessionOperationOutcome.failed;
      }
    }
    final idempotencyKey =
        '${kind.id}:${session.id}:${binding.branchKey}:${binding.turnId}:${binding.swipeIndex}'
        '${scopeSuffix.isEmpty ? '' : ':$scopeSuffix'}';
    final now = DateTime.now().toUtc();
    final draft = SessionOperation(
      id: 'op_${now.microsecondsSinceEpoch}_${++_sequence}',
      sessionId: session.id,
      kind: kind,
      idempotencyKey: idempotencyKey,
      branchKey: binding.branchKey,
      sessionRevision: binding.revision,
      turnId: binding.turnId,
      swipeIndex: binding.swipeIndex,
      status: SessionOperationStatus.pending,
      attempt: 0,
      createdAt: now,
      updatedAt: now,
      payload: payload,
    );

    final enqueued = await repo.enqueue(draft);
    final op = enqueued.operation;
    if (enqueued.alreadyExists && op.status == SessionOperationStatus.completed) {
      return SessionOperationOutcome.deduplicated;
    }
    if (enqueued.alreadyExists && op.status == SessionOperationStatus.stale) {
      return SessionOperationOutcome.stale;
    }

    if (!_stillMatches(session, op, allowNewerRevision: allowNewerRevision)) {
      await repo.updateStatus(
        sessionId: session.id,
        operationId: op.id,
        status: SessionOperationStatus.stale,
        errorMessage: 'Binding superseded before start',
      );
      return SessionOperationOutcome.stale;
    }

    await repo.updateStatus(
      sessionId: session.id,
      operationId: op.id,
      status: SessionOperationStatus.running,
      attempt: op.attempt + 1,
      clearError: true,
    );

    try {
      await action();
      if (!_stillMatches(session, op, allowNewerRevision: allowNewerRevision)) {
        await repo.updateStatus(
          sessionId: session.id,
          operationId: op.id,
          status: SessionOperationStatus.stale,
          errorMessage: 'Binding superseded during execution',
        );
        return SessionOperationOutcome.stale;
      }
      await repo.updateStatus(
        sessionId: session.id,
        operationId: op.id,
        status: SessionOperationStatus.completed,
        clearError: true,
      );
      return SessionOperationOutcome.executed;
    } catch (error) {
      await repo.updateStatus(
        sessionId: session.id,
        operationId: op.id,
        status: SessionOperationStatus.failed,
        errorMessage: error.toString(),
      );
      return SessionOperationOutcome.failed;
    }
  }

  /// 分支切换、编辑历史、切换 swipe 或删除回合后，将过期的未完成操作全部作废。
  Future<void> invalidateStale(ChatSession session) async {
    final repo = repository;
    if (repo == null) return;
    final latest = _latestCompleteTurn(session);
    await repo.markStaleExcept(
      sessionId: session.id,
      liveBranchKey: computeSessionBranchKey(session),
      liveSessionRevision: session.revision,
      liveTurnId: latest?.id,
      liveSwipeIndex: latest?.selectedReply,
    );
  }

  /// 应用重启加载会话后扫描未完成操作：仍匹配当前分支与 swipe 的交给调用方恢复，其余标记 stale。
  Future<List<SessionOperation>> recoverPending(ChatSession session) async {
    final repo = repository;
    if (repo == null) return const [];
    await invalidateStale(session);
    return repo.loadRecoverable(session.id);
  }

  bool _stillMatches(
    ChatSession session,
    SessionOperation operation, {
    required bool allowNewerRevision,
  }) {
    final live = currentSession();
    if (live == null || live.id != session.id) return false;
    final latest = _latestCompleteTurn(live);
    return operation.matchesBinding(
      liveBranchKey: computeSessionBranchKey(live),
      liveSessionRevision: live.revision,
      liveTurnId: latest?.id,
      liveSwipeIndex: latest?.selectedReply,
      allowNewerRevision: allowNewerRevision,
    );
  }
}
