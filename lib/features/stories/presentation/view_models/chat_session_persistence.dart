// 调度会话检查点与串行写入，并支持备份暂停、可靠排空和退役后禁止保存。
import 'dart:async';

import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/repositories/chat_session_repository.dart';

final class ChatSessionPersistence {
  ChatSessionPersistence({
    required this.repository,
    required this.onChanged,
    this.checkpointInterval = const Duration(milliseconds: 500),
  });

  final ChatSessionRepository repository;
  final void Function() onChanged;
  final Duration checkpointInterval;
  final Map<String, Timer> _timers = {};
  final Map<String, _SaveSlot> _slots = {};
  final Set<String> _deleting = {};

  bool get supportsDeletion => repository is ChatSessionDeletion;
  bool isDeleting(String id) => _deleting.contains(id);
  bool _disposed = false;
  bool _paused = false;
  bool _retired = false;

  void checkpoint(ChatSession session) {
    if (_disposed ||
        _paused ||
        _retired ||
        session.saveFailed ||
        isDeleting(session.id)) {
      return;
    }
    _timers.putIfAbsent(
      session.id,
      () => Timer(checkpointInterval, () {
        _timers.remove(session.id);
        if (!session.saveFailed) {
          unawaited(save(session));
        }
      }),
    );
  }

  Future<bool> save(ChatSession session, {bool allowPaused = false}) {
    if (_retired || (_paused && !allowPaused)) {
      return Future.value(false);
    }
    if (isDeleting(session.id)) {
      return Future.value(false);
    }
    _timers.remove(session.id)?.cancel();
    if (!session.dirty) {
      return Future.value(true);
    }
    final slot = _slots.putIfAbsent(session.id, () => _SaveSlot(session));
    // Freeze before enqueueing: later deltas must not mutate this write.
    final ChatSessionSnapshot snapshot;
    try {
      snapshot = session.snapshot();
    } catch (_) {
      session.saveFailed = true;
      if (!_disposed) {
        onChanged();
      }
      return Future.value(false);
    }
    final waiter = _SaveWaiter(snapshot.revision);
    if (snapshot.revision <= slot.writingRevision && !slot.running) {
      return Future.value(true);
    }
    if (snapshot.revision <= slot.writingRevision && slot.running) {
      slot.waiters.add(waiter);
      return waiter.result.future;
    }
    if (snapshot.revision <= slot.session.savedRevision) {
      return Future.value(true);
    }
    slot.waiters.add(waiter);
    if (snapshot.revision > slot.writingRevision &&
        snapshot.revision >= (slot.pending?.revision ?? 0)) {
      slot.pending = snapshot;
    }
    session.saving = true;
    if (!slot.running) {
      slot.running = true;
      slot.drained = _drain(slot);
    }
    if (!_disposed) {
      onChanged();
    }
    return waiter.result.future;
  }

  /// Save a frozen candidate without touching the live session or its save
  /// revision. Publication belongs to the ViewModel after its final lease check.
  Future<bool> saveGuarded(
    ChatSession session,
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    final writer = repository;
    bool current() =>
        !_disposed &&
        !_paused &&
        !_retired &&
        !isDeleting(session.id) &&
        session.revision == expectedRevision &&
        isCurrent();
    if (writer is! ChatSessionGuardedWrite || !current()) return false;
    if (!await save(session) || !current()) return false;
    await _slots[session.id]?.drained;
    if (!current()) return false;
    return (writer as ChatSessionGuardedWrite).saveGuarded(
      snapshot,
      expectedRevision: expectedRevision,
      isCurrent: current,
    );
  }

  Future<bool> delete(ChatSession session) async {
    final deletion = repository;
    if (_disposed ||
        _paused ||
        _retired ||
        deletion is! ChatSessionDeletion ||
        !_deleting.add(session.id)) {
      return false;
    }
    _timers.remove(session.id)?.cancel();
    try {
      await _slots[session.id]?.drained;
      if (_paused || _retired || _disposed) {
        _deleting.remove(session.id);
        return false;
      }
      await (deletion as ChatSessionDeletion).delete(
        session.snapshot(),
        savedRevision: session.savedRevision,
      );
      _slots.remove(session.id);
      // Keep the barrier until the owner removes the session from its catalog.
      return true;
    } catch (_) {
      _deleting.remove(session.id);
      if (session.dirty) {
        checkpoint(session);
      }
      return false;
    }
  }

  void finishDeletion(String id) => _deleting.remove(id);

  Future<void> _drain(_SaveSlot slot) async {
    while (slot.pending != null) {
      final snapshot = slot.pending!;
      slot.pending = null;
      slot.writingRevision = snapshot.revision;
      var succeeded = false;
      try {
        await repository.save(snapshot);
        succeeded = true;
        if (snapshot.revision > slot.session.savedRevision) {
          slot.session.savedRevision = snapshot.revision;
        }
        // An older success must not hide a failure while newer state is dirty.
        if (snapshot.revision >= slot.session.revision) {
          slot.session.saveFailed = false;
        }
      } catch (_) {
        slot.session.saveFailed = true;
      }
      final resolved = slot.waiters
          .where((waiter) => waiter.revision <= snapshot.revision)
          .toList();
      slot.waiters.removeWhere((waiter) => resolved.contains(waiter));
      for (final waiter in resolved) {
        waiter.result.complete(succeeded);
      }
      slot.writingRevision = 0;
      if (!_disposed) {
        onChanged();
      }
    }
    slot.running = false;
    slot.session.saving = false;
    if (slot.waiters.isNotEmpty) {
      final remaining = List<_SaveWaiter>.of(slot.waiters);
      slot.waiters.clear();
      for (final waiter in remaining) {
        waiter.result.complete(!slot.session.saveFailed);
      }
    }
    if (!_disposed) {
      onChanged();
    }
  }

  void pauseForBackup() {
    _paused = true;
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
  }

  void resumeAfterBackup() {
    if (!_retired) {
      _paused = false;
    }
  }

  void retireAfterRestore() {
    _paused = true;
    _retired = true;
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
  }

  /// Waits for already accepted writes without retrying a failed snapshot.
  Future<void> drainAccepted() async {
    while (_slots.values.any((slot) => slot.running)) {
      await Future.wait([
        for (final slot in _slots.values)
          if (slot.running) slot.drained ?? Future<void>.value(),
      ]);
    }
  }

  Future<bool> flush(
    Iterable<ChatSession> sessions, {
    bool allowPaused = false,
  }) async {
    final results = await Future.wait([
      for (final session in sessions) save(session, allowPaused: allowPaused),
    ]);
    await drainAccepted();
    return results.every((result) => result);
  }

  void dispose(Iterable<ChatSession> sessions, {bool flushOnDispose = true}) {
    _disposed = true;
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    // Best effort only; normal operation already checkpoints and commits turns.
    if (flushOnDispose && !_paused && !_retired) {
      unawaited(flush(sessions));
    }
  }
}

final class _SaveSlot {
  _SaveSlot(this.session);
  final ChatSession session;
  ChatSessionSnapshot? pending;
  int writingRevision = 0;
  bool running = false;
  Future<void>? drained;
  final List<_SaveWaiter> waiters = [];
}

final class _SaveWaiter {
  _SaveWaiter(this.revision);
  final int revision;
  final result = Completer<bool>();
}
