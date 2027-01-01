// 在当前会话每新增 N 条已落盘消息后，经手动摘要同一路径在后台生成并保存一条摘要记忆。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_summary_draft.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/widgets/memory_auto_summary_controls.dart';

import '../../domain/models/chat_auto_summary.dart';
import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import '../view_models/chat_session_settings_token.dart';
import 'session_operation_coordinator.dart';

typedef ChatAutoSummaryOperationRunner = Future<bool> Function({
  required ChatSession session,
  required ChatTurn turn,
  required String scopeSuffix,
  required Map<String, Object?> payload,
  required bool reconcileOnly,
  required Future<bool> Function() action,
  required Future<bool> Function() reconcile,
});

final class ChatAutoSummaryScheduler extends ChangeNotifier
    implements MemoryAutoSummaryControls {
  ChatAutoSummaryScheduler({
    required this._memory,
    required this._session,
    required this._captureSettings,
    required this._isSettingsCurrent,
    required this._isIdle,
    required this._canEditSettings,
    required this._start,
    required this._persist,
    required this._runOperation,
  });

  final MemoryRepository? _memory;
  final ChatSession? Function() _session;
  final ChatSessionSettingsToken? Function() _captureSettings;
  final bool Function(ChatSessionSettingsToken) _isSettingsCurrent;

  /// 没有回复生成、手动或自动摘要、消息编辑与设置保存在进行。
  final bool Function() _isIdle;

  /// 与其他会话设置相同：回复生成或设置保存期间不改间隔。
  final bool Function() _canEditSettings;
  final MemorySummaryOperation? Function(ChatSessionSettingsToken) _start;

  /// 标记会话已修改并落盘；返回是否保存成功。
  final Future<bool> Function(ChatSession) _persist;
  final ChatAutoSummaryOperationRunner _runOperation;

  /// 每个会话最近一次尝试时的消息条数；条数不变时不再重试。
  final _attemptedAt = <String, int>{};
  _Run? _run;
  Object? _failure;
  String? _failureSessionId;
  int _savedSerial = 0;
  bool _polling = false;
  bool _disposed = false;

  @override
  List<int> get intervals => ChatAutoSummary.intervals;

  @override
  int get interval => _session()?.autoSummary.interval ?? 0;

  @override
  int? get lastSummaryCount => _session()?.autoSummary.lastSummaryCount;

  @override
  bool get running => _run != null && _run!.sessionId == _session()?.id;

  @override
  bool get canChange =>
      _memory != null && _captureSettings() != null && _canEditSettings();

  @override
  int get savedSerial => _savedSerial;

  @override
  Object? get failure => _failureSessionId == _session()?.id ? _failure : null;

  @override
  Future<bool> setInterval(int value) async {
    final session = _session();
    final token = _captureSettings();
    if (session == null ||
        token == null ||
        !canChange ||
        !ChatAutoSummary.intervals.contains(value)) {
      return false;
    }
    final next = session.autoSummary.withInterval(
      value,
      currentCount: countMessages(session),
    );
    if (next == session.autoSummary) return true;
    session.autoSummary = next;
    _attemptedAt.remove(session.id);
    _clearFailure(session.id);
    _notify();
    final saved = await _persist(session);
    if (saved && _isSettingsCurrent(token)) schedule();
    return saved;
  }

  @override
  void cancel() {
    final run = _run;
    if (run == null) return;
    _run = null;
    run.cancel();
    _notify();
  }

  /// 取消当前摘要并等待其生成请求彻底结束，供会话删除使用。
  Future<void> cancelAndWait() async {
    final run = _run;
    if (run == null) return;
    _run = null;
    run.cancel();
    try {
      await run.done;
    } catch (_) {
      // 删除会话时只需要收敛任务，不把摘要失败传播给删除操作。
    }
    _notify();
  }

  /// 会话状态变化后调用；在微任务中检查，避免在通知链中重入。
  void schedule() {
    if (_polling || _disposed) return;
    _polling = true;
    scheduleMicrotask(() {
      _polling = false;
      unawaited(_execute());
    });
  }

  Future<bool> resumeOperation({
    required String sessionId,
    required String turnId,
    required int summaryCount,
    required String entryId,
    required bool reconcileOnly,
  }) => _execute(
    recovery: (
      sessionId: sessionId,
      turnId: turnId,
      summaryCount: summaryCount,
      entryId: entryId,
      reconcileOnly: reconcileOnly,
    ),
  );

  Future<bool> _execute({
    ({
      String sessionId,
      String turnId,
      int summaryCount,
      String entryId,
      bool reconcileOnly,
    })? recovery,
  }) async {
    final memory = _memory;
    if (_disposed || _run != null || memory == null) return false;
    final session = _session();
    final token = _captureSettings();
    if (session == null ||
        token == null ||
        session.dirty ||
        session.saving ||
        session.saveFailed ||
        !_isIdle()) {
      return false;
    }
    final count = countMessages(session);
    final settings = session.autoSummary;
    final due = settings.isDue(count);
    final summarized = settings.lastSummaryCount == count &&
        settings.baseCount == count;
    if (recovery == null) {
      if (settings.needsRebase(count)) {
        session.autoSummary = settings.rebasedTo(count);
        unawaited(_persist(session));
        return false;
      }
      if (!due || _attemptedAt[session.id] == count) return false;
    } else if (session.id != recovery.sessionId ||
        count != recovery.summaryCount ||
        (!due && !summarized)) {
      return false;
    }
    final turn = session.turns.reversed
        .where((item) => item.status == ChatTurnStatus.complete)
        .firstOrNull;
    if (turn == null) return false;
    final entryId = 'auto-${computeSessionBranchKey(session)}';
    if (recovery != null &&
        (turn.id != recovery.turnId || entryId != recovery.entryId)) {
      return false;
    }
    final reconcileOnly = recovery?.reconcileOnly == true || summarized;
    final stream = session.messageStream;
    final run = _Run(session.id);
    _attemptedAt[session.id] = count;
    _run = run;
    _clearFailure(session.id);
    _notify();

    bool current() =>
        !_disposed &&
        !run.cancelled &&
        identical(_run, run) &&
        identical(_session(), session) &&
        identical(session.messageStream, stream) &&
        _isSettingsCurrent(token);

    bool unchanged() => current() && identical(session.autoSummary, settings);

    Future<bool> recordCount() async {
      if (!unchanged()) return false;
      if (summarized) return true;
      final updated = settings.withSummarized(count);
      session.autoSummary = updated;
      var saved = false;
      try {
        saved = await _persist(session);
        return saved && current() && identical(session.autoSummary, updated);
      } finally {
        if (!saved && identical(session.autoSummary, updated)) {
          session.autoSummary = settings;
          if (session.saveFailed) _attemptedAt.remove(session.id);
        }
      }
    }

    Future<bool> ensureEntry({required bool allowGeneration}) async {
      if (!unchanged()) return false;
      final entries = await memory.loadEntries(session.id);
      if (!unchanged()) return false;
      final entry = entries.where((item) => item.id == entryId).firstOrNull;
      if (entry != null) return entry.content.trim().isNotEmpty;
      if (!allowGeneration || !due || !_isIdle() || session.saveFailed) {
        return false;
      }
      final operation = _start(token);
      if (operation == null) return false;
      run.operation = operation;
      try {
        if (!unchanged()) return false;
        final draft = await operation.result;
        if (!unchanged() || draft == null || draft.content.trim().isEmpty) {
          return false;
        }
        final latest = await memory.loadEntries(session.id);
        if (!unchanged()) return false;
        final saved = latest.where((item) => item.id == entryId).firstOrNull;
        if (saved != null) return saved.content.trim().isNotEmpty;
        final next = MemoryEntry(
          id: entryId,
          content: draft.content,
          createdAt: DateTime.now().toUtc(),
          turnRange: draft.turnRange,
        );
        if (!await operation.saveEntries([next, ...latest])) return false;
        if (!unchanged()) return false;
        _savedSerial++;
        return true;
      } finally {
        operation.cancel();
        run.operation = null;
      }
    }

    void report(Object failure) {
      if (!current()) return;
      if (failure is ChatFailure && failure.kind == ChatFailureKind.notConfigured) {
        return;
      }
      _setFailure(session.id, failure);
    }

    Future<bool> perform({required bool allowGeneration}) async {
      try {
        if (!await ensureEntry(allowGeneration: allowGeneration)) return false;
        return await recordCount();
      } catch (failure) {
        report(failure);
        return false;
      }
    }

    try {
      return await _runOperation(
        session: session,
        turn: turn,
        scopeSuffix: '$count:$entryId',
        payload: {'summaryCount': count, 'entryId': entryId},
        reconcileOnly: reconcileOnly,
        action: () => perform(allowGeneration: !reconcileOnly),
        reconcile: () => perform(allowGeneration: false),
      );
    } catch (failure) {
      report(failure);
      return false;
    } finally {
      run.operation?.cancel();
      if (identical(_run, run)) _run = null;
      run.complete();
      _notify();
      if (recovery == null) schedule();
    }
  }

  /// 与摘要来源相同：已完成回合中进入历史的用户消息与选中回复各计一条。
  static int countMessages(ChatSession session) {
    var count = 0;
    for (final turn in session.turns) {
      if (turn.status != ChatTurnStatus.complete) continue;
      if (turn.userVisibility.includedInHistory &&
          turn.userText.trim().isNotEmpty) {
        count++;
      }
      if (turn.assistantVisibility.includedInHistory &&
          turn.assistantText.trim().isNotEmpty) {
        count++;
      }
    }
    return count;
  }

  void _setFailure(String sessionId, Object failure) {
    _failure = failure;
    _failureSessionId = sessionId;
  }

  void _clearFailure(String sessionId) {
    if (_failureSessionId != sessionId) return;
    _failure = null;
    _failureSessionId = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final run = _run;
    _run = null;
    run?.cancel();
    super.dispose();
  }
}

final class _Run {
  _Run(this.sessionId);

  final String sessionId;
  final _done = Completer<void>();
  MemorySummaryOperation? operation;
  bool cancelled = false;

  Future<void> get done => _done.future;

  void cancel() {
    cancelled = true;
    operation?.cancel();
  }

  void complete() {
    if (!_done.isCompleted) _done.complete();
  }
}
