// 协调会话回复后的持久化 operation：统一 MVU 事务、规则、摘要、索引、生图与地图同步的幂等与过期校验。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/models/session_operation.dart';
import '../../domain/repositories/session_operation_repository.dart';

final _branchKeyCache = Expando<({String sessionId, String digest})>();

/// 根据当前会话的完整回合序列与各回合选中 swipe 计算确定性分支指纹。
String computeSessionBranchKey(ChatSession session, {String? throughTurnId}) {
  final turns = session.turns;
  if (throughTurnId == null) {
    final cached = _branchKeyCache[turns];
    if (cached != null && cached.sessionId == session.id) return cached.digest;
  }
  final branch = <Object?>[session.id];
  for (final turn in turns) {
    if (turn.status != ChatTurnStatus.complete) continue;
    branch.add(<Object?>[
      turn.id,
      turn.userText,
      turn.userVisibility.name,
      turn.assistantVisibility.name,
      turn.selectedReply,
      turn.assistantCandidateIdAt(turn.selectedReply),
      turn.assistantText,
    ]);
    if (turn.id == throughTurnId) {
      return sha256.convert(utf8.encode(jsonEncode(branch))).toString();
    }
  }
  if (throughTurnId != null) return '';
  final result = sha256.convert(utf8.encode(jsonEncode(branch))).toString();
  _branchKeyCache[turns] = (sessionId: session.id, digest: result);
  return result;
}

/// 单次持久 operation 的执行结果。
enum SessionOperationOutcome {
  executed,
  deduplicated,
  deferred,
  stale,
  failed;

  bool get succeeded => this == executed || this == deduplicated;
}

final class SessionOperationDeferred implements Exception {
  const SessionOperationDeferred();
}

final class _InFlightSessionOperation {
  _InFlightSessionOperation(this.operation);

  SessionOperation operation;
  late final Future<SessionOperationOutcome> future;
}

final class SessionOperationCoordinator {
  SessionOperationCoordinator({
    required this.repository,
    required this.currentSession,
    this.findSession,
  });

  final SessionOperationRepository? repository;
  final ChatSession? Function() currentSession;
  final ChatSession? Function(String)? findSession;
  int _sequence = 0;
  final Map<String, _InFlightSessionOperation> _inFlight = {};
  final _mvuGeneration = Expando<Object>();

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
    String? idempotencyKeyOverride,
    Map<String, Object?> payload = const {},
    bool allowNewerRevision = true,
    bool allowRunningRecovery = false,
    Future<bool> Function()? reconcile,
    String? Function()? settledBranchKey,
  }) {
    final branchKey = computeSessionBranchKey(session);
    final idempotencyKey = idempotencyKeyOverride ??
        '${kind.id}:${session.id}:$branchKey:${turn.id}:${turn.selectedReply}'
        '${scopeSuffix.isEmpty ? '' : ':$scopeSuffix'}';
    final existing = _inFlight[idempotencyKey];
    if (existing != null) {
      if (kind != SessionOperationKind.mvuSettlement) return existing.future;
      return existing.future.then(
        (outcome) => outcome == SessionOperationOutcome.executed
            ? SessionOperationOutcome.deduplicated
            : outcome,
      );
    }
    final now = DateTime.now().toUtc();
    final draft = SessionOperation(
      id: 'op_${now.microsecondsSinceEpoch}_${++_sequence}',
      sessionId: session.id,
      kind: kind,
      idempotencyKey: idempotencyKey,
      branchKey: branchKey,
      sessionRevision: session.revision,
      turnId: turn.id,
      swipeIndex: turn.selectedReply,
      status: SessionOperationStatus.pending,
      attempt: 0,
      createdAt: now,
      updatedAt: now,
      payload: payload,
    );

    final inFlight = _InFlightSessionOperation(draft);
    if (kind == SessionOperationKind.mvuSettlement) {
      _mvuGeneration[session] = Object();
    }
    final future = Future.microtask(
      () => _execute(
        session,
        draft,
        action,
        allowNewerRevision: allowNewerRevision,
        allowRunningRecovery: allowRunningRecovery,
        reconcile: reconcile,
        settledBranchKey: settledBranchKey,
        candidateId: kind == SessionOperationKind.mvuSettlement
            ? turn.assistantCandidateIdAt(turn.selectedReply)
            : null,
      ),
    ).whenComplete(() {
      if (identical(_inFlight[idempotencyKey], inFlight)) {
        _inFlight.remove(idempotencyKey);
      }
    });
    inFlight.future = future;
    _inFlight[idempotencyKey] = inFlight;
    return future;
  }

  Future<SessionOperationOutcome> runChecked({
    required ChatSession session,
    required ChatTurn turn,
    required SessionOperationKind kind,
    required Future<bool> Function() action,
    String scopeSuffix = '',
    String? idempotencyKeyOverride,
    Map<String, Object?> payload = const {},
    bool allowRunningRecovery = false,
    Future<bool> Function()? reconcile,
    String? Function()? settledBranchKey,
  }) => run(
    session: session,
    turn: turn,
    kind: kind,
    scopeSuffix: scopeSuffix,
    idempotencyKeyOverride: idempotencyKeyOverride,
    payload: payload,
    allowRunningRecovery: allowRunningRecovery,
    reconcile: reconcile,
    settledBranchKey: settledBranchKey,
    action: () async {
      if (!await action()) throw StateError('Operation did not complete');
    },
  );

  Future<SessionOperationOutcome> _execute(
    ChatSession session,
    SessionOperation draft,
    Future<void> Function() action, {
    required bool allowNewerRevision,
    required bool allowRunningRecovery,
    required Future<bool> Function()? reconcile,
    required String? Function()? settledBranchKey,
    required String? candidateId,
  }) async {
    final repo = repository;
    var operation = draft;
    final isMvu = draft.kind == SessionOperationKind.mvuSettlement;
    String? settledBranch;
    bool detached() => isMvu && !_ownsSession(session);
    bool current() {
      if (isMvu) {
        final tail = session.turns.lastOrNull;
        if (candidateId == null ||
            tail?.assistantCandidateIdAt(operation.swipeIndex) != candidateId) {
          return false;
        }
      }
      return _stillMatches(
        session,
        operation,
        allowNewerRevision: allowNewerRevision,
        settledBranch: settledBranch,
      );
    }
    var reconcileOnly = false;
    var ownsClaim = false;
    try {
      if (detached()) return SessionOperationOutcome.deferred;
      if (!current()) return SessionOperationOutcome.stale;
      if (repo != null) {
        operation = (await repo.enqueue(draft)).operation;
        _inFlight[draft.idempotencyKey]?.operation = operation;
        settledBranch = operation.payload['settledBranchKey'] as String?;
        if (detached()) return SessionOperationOutcome.deferred;
        if (!current()) {
          if (isMvu && operation.status.isRecoverable) await markStale(operation);
          return SessionOperationOutcome.stale;
        }
        if (operation.status == SessionOperationStatus.completed) {
          return SessionOperationOutcome.deduplicated;
        }
        if (operation.status == SessionOperationStatus.failed) {
          if (reconcile != null && await reconcile()) {
            return current()
                ? SessionOperationOutcome.deduplicated
                : SessionOperationOutcome.stale;
          }
          return SessionOperationOutcome.failed;
        }
        if (operation.status == SessionOperationStatus.stale) {
          return SessionOperationOutcome.stale;
        }
        if (operation.status == SessionOperationStatus.running &&
            !allowRunningRecovery) {
          if (reconcile == null) return SessionOperationOutcome.failed;
          reconcileOnly = true;
        }
        final claimed = await repo.updateStatus(
          sessionId: session.id,
          operationId: operation.id,
          status: SessionOperationStatus.running,
          attempt: operation.attempt + 1,
          clearError: true,
        );
        if (claimed == null || claimed.status != SessionOperationStatus.running) {
          return SessionOperationOutcome.stale;
        }
        operation = claimed;
        _inFlight[draft.idempotencyKey]?.operation = operation;
        ownsClaim = true;
      }
      if (current()) {
        if (reconcileOnly) {
          if (!await reconcile!()) throw StateError('Operation interrupted');
        } else {
          await action();
          if (isMvu) settledBranch = settledBranchKey?.call();
        }
        if (isMvu && settledBranch != null && repo != null) {
          final updated = await repo.updatePayload(
            sessionId: operation.sessionId,
            operationId: operation.id,
            payload: Map.unmodifiable({
              ...operation.payload,
              'settledBranchKey': settledBranch,
            }),
          );
          if (updated == null) throw const SessionOperationDeferred();
          operation = updated;
          _inFlight[draft.idempotencyKey]?.operation = updated;
        }
      }
      if (detached()) return SessionOperationOutcome.deferred;
      final status = current()
          ? SessionOperationStatus.completed
          : SessionOperationStatus.stale;
      if (repo != null) {
        final written = await repo.updateStatus(
          sessionId: session.id,
          operationId: operation.id,
          status: status,
          attempt: operation.attempt,
          clearError: true,
        );
        if (written == null) {
          return isMvu
              ? SessionOperationOutcome.deferred
              : SessionOperationOutcome.failed;
        }
        if (written.status != status) return SessionOperationOutcome.stale;
        if (detached()) return SessionOperationOutcome.deferred;
        if (isMvu && !current()) return SessionOperationOutcome.stale;
      }
      return status == SessionOperationStatus.completed
          ? SessionOperationOutcome.executed
          : SessionOperationOutcome.stale;
    } on SessionOperationDeferred {
      final liveSettled = isMvu && !detached()
          ? _resolveSettledBranch(operation, settledBranch)
          : settledBranch;
      if (liveSettled != null) {
        settledBranch = liveSettled;
        await _persistSettledBranch(operation, settledBranch);
      }
      if (isMvu && !detached() && !current()) {
        if (ownsClaim) await markStale(operation);
        return SessionOperationOutcome.stale;
      }
      return SessionOperationOutcome.deferred;
    } catch (error) {
      final liveSettled = isMvu && !detached()
          ? _resolveSettledBranch(operation, settledBranch)
          : settledBranch;
      if (liveSettled != null) {
        settledBranch = liveSettled;
        await _persistSettledBranch(operation, settledBranch);
      }
      if (detached()) return SessionOperationOutcome.deferred;
      if (isMvu && ownsClaim && !current()) {
        await markStale(operation);
        return SessionOperationOutcome.stale;
      }
      if (isMvu) {
        return SessionOperationOutcome.deferred;
      }
      if (ownsClaim) await _fail(operation, error.toString());
      return SessionOperationOutcome.failed;
    }
  }

  String? _resolveSettledBranch(
    SessionOperation operation,
    String? existing,
  ) {
    if (existing != null) return existing;
    final recorded = _inFlight[operation.idempotencyKey]
        ?.operation
        .payload['settledBranchKey'];
    if (recorded is String && recorded.isNotEmpty) return recorded;
    return null;
  }

  Future<void> _persistSettledBranch(
    SessionOperation operation,
    String? settledBranch,
  ) async {
    if (settledBranch == null) return;
    try {
      final updated = await repository?.updatePayload(
        sessionId: operation.sessionId,
        operationId: operation.id,
        payload: Map.unmodifiable({
          ...operation.payload,
          'settledBranchKey': settledBranch,
        }),
      );
      if (updated != null) {
        final active = _inFlight[operation.idempotencyKey];
        if (active != null) active.operation = updated;
      }
    } catch (_) {}
  }

  Future<void> recordSettledBranch(
    ChatSession session,
    ChatTurn turn,
    String originalBranch,
    String settledBranch, {
    String? idempotencyKeyOverride,
  }) async {
    final key = idempotencyKeyOverride ??
        '${SessionOperationKind.mvuSettlement.id}:${session.id}:$originalBranch:${turn.id}:${turn.selectedReply}';
    final inFlight = _inFlight[key];
    final operation = inFlight?.operation ??
        (await repository?.loadLog(session.id))?.findByIdempotencyKey(key);
    if (operation == null || !operation.status.isRecoverable) {
      throw const SessionOperationDeferred();
    }
    final payload = Map<String, Object?>.unmodifiable({
      ...operation.payload,
      'settledBranchKey': settledBranch,
    });
    final updated = repository == null
        ? operation.copyWith(payload: payload)
        : await repository!.updatePayload(
            sessionId: session.id,
            operationId: operation.id,
            payload: payload,
          );
    if (updated == null) throw const SessionOperationDeferred();
    if (inFlight != null) inFlight.operation = updated;
  }

  Future<void> failInterrupted(SessionOperation operation) async {
    if (_inFlight.containsKey(operation.idempotencyKey)) return;
    await _fail(operation, 'Operation interrupted');
  }

  Future<void> markStale(SessionOperation operation) async {
    try {
      await repository?.updateStatus(
        sessionId: operation.sessionId,
        operationId: operation.id,
        status: SessionOperationStatus.stale,
        attempt: operation.attempt,
        errorMessage: 'Session branch or physical tail superseded',
      );
    } catch (_) {}
  }

  Future<void> _fail(SessionOperation operation, String message) async {
    try {
      await repository?.updateStatus(
        sessionId: operation.sessionId,
        operationId: operation.id,
        status: SessionOperationStatus.failed,
        attempt: operation.attempt,
        errorMessage: message,
      );
    } catch (_) {}
  }

  /// 分支切换、编辑历史、切换 swipe 或删除回合后，将过期的未完成操作全部作废。
  Future<void> invalidateStale(ChatSession session) async {
    final repo = repository;
    if (repo == null || !_ownsSession(session)) return;
    final latest = _latestCompleteTurn(session);
    try {
      if (!_ownsSession(session)) return;
      final pending = await repo.loadRecoverable(session.id);
      if (!_ownsSession(session)) return;
      final liveBranch = computeSessionBranchKey(session);
      final settledBranches = <String>{
        for (final operation in pending)
          if (operation.kind == SessionOperationKind.mvuSettlement &&
              operation.turnId == latest?.id &&
              operation.swipeIndex == latest?.selectedReply &&
              operation.payload['settledBranchKey'] is String &&
              operation.payload['settledBranchKey'] == liveBranch)
            operation.payload['settledBranchKey'] as String,
      };
      if (!_ownsSession(session)) return;
      await repo.markStaleExcept(
        sessionId: session.id,
        liveBranchKey: computeSessionBranchKey(session),
        liveSessionRevision: session.revision,
        liveTurnId: latest?.id,
        liveSwipeIndex: latest?.selectedReply,
        liveMvuSettledBranchKeys: settledBranches,
      );
    } catch (_) {}
  }

  /// 应用重启加载会话后扫描未完成操作：仍匹配当前分支与 swipe 的交给调用方恢复，其余标记 stale。
  Future<List<SessionOperation>> recoverPending(ChatSession session) async {
    final repo = repository;
    if (repo == null) return const [];
    try {
      while (_ownsSession(session)) {
        final activeMvu = [
          for (final entry in _inFlight.values)
            if (entry.operation.sessionId == session.id &&
                entry.operation.kind == SessionOperationKind.mvuSettlement)
              entry.future,
        ];
        if (activeMvu.isNotEmpty) {
          await Future.wait(activeMvu);
          continue;
        }
        final generation = _mvuGeneration[session];
        bool stable() =>
            _ownsSession(session) && identical(generation, _mvuGeneration[session]);
        await invalidateStale(session);
        if (!stable()) continue;
        final pending = await repo.loadRecoverable(session.id);
        if (!stable()) continue;
        final recoverable = <SessionOperation>[];
        for (final operation in pending) {
          if (_inFlight.containsKey(operation.idempotencyKey)) continue;
          if (_stillMatches(
            session,
            operation,
            allowNewerRevision: true,
            settledBranch: operation.payload['settledBranchKey'] as String?,
          )) {
            recoverable.add(operation);
          } else if (operation.kind == SessionOperationKind.mvuSettlement) {
            await markStale(operation);
            if (!stable()) break;
          }
        }
        if (stable()) return recoverable;
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  bool _ownsSession(ChatSession session) {
    final lookup = findSession;
    final live = lookup == null ? currentSession() : lookup(session.id);
    return identical(live, session);
  }

  bool _stillMatches(
    ChatSession session,
    SessionOperation operation, {
    required bool allowNewerRevision,
    String? settledBranch,
  }) {
    if (session.id != operation.sessionId || !_ownsSession(session)) return false;
    final latest = operation.kind == SessionOperationKind.mvuSettlement
        ? session.turns.lastOrNull
        : _latestCompleteTurn(session);
    if (latest == null || latest.status != ChatTurnStatus.complete) return false;
    final branch = computeSessionBranchKey(session);
    final allowedSettled =
        operation.kind == SessionOperationKind.mvuSettlement &&
            settledBranch != null &&
            branch == settledBranch;
    if (branch != operation.branchKey && !allowedSettled) {
      return false;
    }
    return operation.matchesBinding(
      liveBranchKey: allowedSettled ? operation.branchKey : branch,
      liveSessionRevision: session.revision,
      liveTurnId: latest.id,
      liveSwipeIndex: latest.selectedReply,
      allowNewerRevision: allowNewerRevision,
    );
  }
}
