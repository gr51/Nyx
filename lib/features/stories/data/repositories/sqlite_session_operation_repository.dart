// 基于共享 SQLite 文档存储实现会话持久 operation 仓库，支持 CAS 串行写入与备份冻结。
import 'dart:async';

import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/core/storage/repository_operation_gate.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';

import '../../domain/models/session_operation.dart';
import '../../domain/repositories/session_operation_repository.dart';

final class SqliteSessionOperationRepository
    implements SessionOperationRepository, BackupWriterLifecycleOwner {
  SqliteSessionOperationRepository({required this._store});

  static const String namespace = 'session_operations_v1';

  final SqliteNamespaceStore _store;
  final _operations = RepositoryOperationGate();
  final _queues = <String, Future<void>>{};
  Future<void>? _disposing;

  String _keyFor(String sessionId) {
    if (sessionId.trim().isEmpty) {
      throw ArgumentError.value(sessionId, 'sessionId');
    }
    return 'session_$sessionId';
  }

  Future<T> _serialized<T>(String sessionId, Future<T> Function() action) {
    final previous = _queues[sessionId] ?? Future<void>.value();
    final completer = Completer<T>();
    final next = previous.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    late final Future<void> tracked;
    tracked = next.whenComplete(() {
      if (identical(_queues[sessionId], tracked)) {
        _queues.remove(sessionId);
      }
    });
    _queues[sessionId] = tracked;
    return completer.future;
  }

  Future<({SessionOperationLog log, int? revision})> _readRaw(
    String sessionId,
  ) async {
    final record = await _store.read(namespace, _keyFor(sessionId));
    if (record == null) {
      return (log: SessionOperationLog(sessionId: sessionId), revision: null);
    }
    return (
      log: SessionOperationLog.fromJson(sessionId, record.document),
      revision: record.revision,
    );
  }

  @override
  Future<SessionOperationLog> loadLog(String sessionId) =>
      _operations.run(() async => (await _readRaw(sessionId)).log, writes: false);

  @override
  Future<({SessionOperation operation, bool alreadyExists})> enqueue(
    SessionOperation operation,
  ) => _serialized(
    operation.sessionId,
    () => _operations.run(() async {
      final current = await _readRaw(operation.sessionId);
      final existing = current.log.findByIdempotencyKey(
        operation.idempotencyKey,
      );
      if (existing != null) {
        return (operation: existing, alreadyExists: true);
      }
      final updated = current.log.upsert(operation);
      await _store.write(
        namespace: namespace,
        key: _keyFor(operation.sessionId),
        document: updated.toJson(),
        expectedRevision: current.revision,
      );
      return (operation: operation, alreadyExists: false);
    }),
  );

  @override
  Future<SessionOperation?> updateStatus({
    required String sessionId,
    required String operationId,
    required SessionOperationStatus status,
    int? attempt,
    String? errorMessage,
    bool clearError = false,
  }) => _serialized(
    sessionId,
    () => _operations.run(() async {
      final current = await _readRaw(sessionId);
      SessionOperation? target;
      for (final item in current.log.operations) {
        if (item.id == operationId) {
          target = item;
          break;
        }
      }
      if (target == null) return null;
      if (target.status.isTerminal) return target;
      if (status == SessionOperationStatus.running) {
        if (attempt != target.attempt + 1) return null;
      } else if (attempt != null && attempt != target.attempt) {
        return null;
      }
      final nextOp = target.copyWith(
        status: status,
        payload: status.isTerminal && target.kind == SessionOperationKind.mvuSettlement
            ? const {}
            : null,
        attempt: attempt ?? target.attempt,
        updatedAt: DateTime.now().toUtc(),
        errorMessage: errorMessage,
        clearError: clearError,
      );
      final updated = current.log.upsert(nextOp);
      await _store.write(
        namespace: namespace,
        key: _keyFor(sessionId),
        document: updated.toJson(),
        expectedRevision: current.revision,
      );
      return nextOp;
    }),
  );

  @override
  Future<SessionOperation?> updatePayload({
    required String sessionId,
    required String operationId,
    required Map<String, Object?> payload,
  }) =>
      _serialized(
        sessionId,
        () => _operations.run(() async {
          final current = await _readRaw(sessionId);
          SessionOperation? target;
          for (final item in current.log.operations) {
            if (item.id == operationId) {
              target = item;
              break;
            }
          }
          if (target == null || !target.status.isRecoverable) return null;
          final updatedOperation = target.copyWith(
            payload: Map.unmodifiable(payload),
            updatedAt: DateTime.now().toUtc(),
          );
          final updatedLog = current.log.upsert(updatedOperation);
          await _store.write(
            namespace: namespace,
            key: _keyFor(sessionId),
            document: updatedLog.toJson(),
            expectedRevision: current.revision,
          );
          return updatedOperation;
        }),
      );

  @override
  Future<int> markStaleExcept({
    required String sessionId,
    required String liveBranchKey,
    required int liveSessionRevision,
    required String? liveTurnId,
    required int? liveSwipeIndex,
    Set<String> liveMvuSettledBranchKeys = const {},
  }) => _serialized(
    sessionId,
    () => _operations.run(() async {
      final current = await _readRaw(sessionId);
      var log = current.log;
      var marked = 0;
      final now = DateTime.now().toUtc();
      for (final item in current.log.operations) {
        if (!item.status.isRecoverable) continue;
        if (item.matchesBinding(
          liveBranchKey: liveBranchKey,
          liveSessionRevision: liveSessionRevision,
          liveTurnId: liveTurnId,
          liveSwipeIndex: liveSwipeIndex,
        )) {
          continue;
        }
        if (item.kind == SessionOperationKind.mvuSettlement &&
            item.turnId == liveTurnId &&
            item.swipeIndex == liveSwipeIndex &&
            liveMvuSettledBranchKeys.contains(
              item.payload['settledBranchKey'],
            )) {
          continue;
        }
        final settledBranch = item.payload['settledBranchKey'];
        if (item.kind == SessionOperationKind.mvuSettlement &&
            settledBranch == liveBranchKey &&
            item.turnId == liveTurnId &&
            item.swipeIndex == liveSwipeIndex &&
            liveSessionRevision >= item.sessionRevision) {
          continue;
        }
        marked++;
        log = log.upsert(
          item.copyWith(
            status: SessionOperationStatus.stale,
            payload: item.kind == SessionOperationKind.mvuSettlement
                ? const {}
                : null,
            updatedAt: now,
            errorMessage: 'Session branch or swipe superseded',
          ),
        );
      }
      if (marked > 0) {
        await _store.write(
          namespace: namespace,
          key: _keyFor(sessionId),
          document: log.toJson(),
          expectedRevision: current.revision,
        );
      }
      return marked;
    }),
  );

  @override
  Future<List<SessionOperation>> loadRecoverable(String sessionId) =>
      _operations.run(
        () async => (await _readRaw(sessionId)).log.recoverable(),
        writes: false,
      );

  @override
  Future<void> deleteSession(String sessionId) => _serialized(
    sessionId,
    () => _operations.run(() async {
      final current = await _readRaw(sessionId);
      final rev = current.revision;
      if (rev == null) return;
      await _store.delete(
        namespace: namespace,
        key: _keyFor(sessionId),
        expectedRevision: rev,
      );
    }),
  );

  @override
  void pauseForBackup() => _operations.pause();

  @override
  Future<void> drainForBackup() => _operations.drain();

  @override
  Future<void> resumeAfterBackup() async => _operations.resume();

  @override
  void retireAfterRestore() => _operations.retire();

  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    retireAfterRestore();
    await _operations.drain(reportFailures: false);
  }
}
