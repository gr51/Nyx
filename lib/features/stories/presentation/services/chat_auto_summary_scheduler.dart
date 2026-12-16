// 在当前会话每新增 N 条已落盘消息后，经手动摘要同一路径在后台生成并保存一条摘要记忆。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_summary_draft.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/widgets/memory_auto_summary_controls.dart';

import '../../domain/models/chat_auto_summary.dart';
import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import '../view_models/chat_session_settings_token.dart';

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
    run.operation.cancel();
    _notify();
  }

  /// 取消当前摘要并等待其生成请求彻底结束，供会话删除使用。
  Future<void> cancelAndWait() async {
    final run = _run;
    if (run == null) return;
    _run = null;
    run.operation.cancel();
    try {
      await run.operation.result;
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
      _poll();
    });
  }

  void _poll() {
    if (_disposed || _run != null || _memory == null) return;
    final session = _session();
    final token = _captureSettings();
    // 只统计已经落盘的消息：保存中或仍有未写入的修改时等下一次通知。
    if (session == null ||
        token == null ||
        session.dirty ||
        session.saving ||
        session.saveFailed ||
        !_isIdle()) {
      return;
    }
    final count = countMessages(session);
    final settings = session.autoSummary;
    if (settings.needsRebase(count)) {
      // 删除消息后从剩余条数重新累计，保存完成的通知会再次检查。
      session.autoSummary = settings.rebasedTo(count);
      unawaited(_persist(session));
      return;
    }
    if (!settings.isDue(count) || _attemptedAt[session.id] == count) return;
    _attemptedAt[session.id] = count;
    final operation = _start(token);
    if (operation == null) return;
    final run = _Run(session.id, operation);
    _run = run;
    _clearFailure(session.id);
    _notify();
    unawaited(_finish(run, session, token, count));
  }

  Future<void> _finish(
    _Run run,
    ChatSession session,
    ChatSessionSettingsToken token,
    int count,
  ) async {
    final operation = run.operation;
    try {
      final draft = await operation.result;
      if (!identical(_run, run)) return;
      // 生成期间会话变化（开始回复、编辑、切换）时放弃本轮，下一条消息落盘后再试。
      if (draft == null) return;
      final existing = await _memory!.loadEntries(session.id);
      if (!identical(_run, run)) return;
      final entry = MemoryEntry(
        id: 'mem-${newOpaqueId()}',
        content: draft.content,
        createdAt: DateTime.now().toUtc(),
        turnRange: draft.turnRange,
      );
      if (!await operation.saveEntries([entry, ...existing])) return;
      _savedSerial++;
      // 先释放摘要占用，再写会话计数，避免写入使摘要来源被判为过期。
      operation.cancel();
      if (!_isSettingsCurrent(token)) return;
      session.autoSummary = session.autoSummary.withSummarized(count);
      await _persist(session);
    } on ChatFailure catch (failure) {
      // 未配置模型属于跳过本轮，下一条消息落盘后再试。
      if (identical(_run, run) &&
          failure.kind != ChatFailureKind.notConfigured) {
        _setFailure(run.sessionId, failure);
      }
    } catch (failure) {
      if (identical(_run, run)) _setFailure(run.sessionId, failure);
    } finally {
      // 手动摘要由记忆页在保存后释放；自动摘要在此释放，不阻塞后续编辑与生成。
      operation.cancel();
      if (identical(_run, run)) _run = null;
      _notify();
      schedule();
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
    run?.operation.cancel();
    super.dispose();
  }
}

final class _Run {
  _Run(this.sessionId, this.operation);

  final String sessionId;
  final MemorySummaryOperation operation;
}
