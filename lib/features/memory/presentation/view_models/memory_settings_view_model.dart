// 管理工坊与会话记忆设置、条目写入和待用户确认的摘要草稿。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';

import '../../domain/models/memory_entry.dart';
import '../../domain/models/memory_settings.dart';
import '../../domain/models/memory_summary_draft.dart';
import '../../domain/repositories/memory_repository.dart';

final class MemorySettingsViewModel extends ChangeNotifier
    implements BackupWriterLifecycleOwner {
  MemorySettingsViewModel(this._repository, {this.sessionId});

  static const _entrySaveFailure = '保存会话记忆条目失败。';
  static const _summaryStale = '对话已变化，请重新生成摘要。';
  final MemoryRepository _repository;
  final String? sessionId;
  Future<void> _writes = Future<void>.value();
  bool _disposed = false;
  bool _paused = false;
  bool _retired = false;
  bool _loading = false;
  bool _hasData = false;
  bool _resetting = false;
  bool _hasSessionOverride = false;
  String? _error;
  Future<void> Function()? _pendingWrite;
  String? _pendingFailure;
  MemorySettings _settings = const MemorySettings();
  List<MemoryEntry> _entries = const [];
  MemorySummaryOperation? _summaryOperation;
  MemorySummaryDraft? _summaryDraft;
  String _summaryText = '';
  String? _summaryError;
  ChatFailureKind? _summaryFailure;
  bool _savingSummary = false;
  Future<void>? _summarySave;

  bool get isSession => sessionId != null;
  bool get loading => _loading;
  bool get hasData => _hasData;
  bool get hasSessionOverride => _hasSessionOverride;
  bool get showsInjectionSettings =>
      !isSession || _repository is SessionMemoryRepository;
  bool get _canEdit =>
      _hasData &&
      !_disposed &&
      !_paused &&
      !_retired &&
      !_loading &&
      !_resetting &&
      !_savingSummary &&
      _error == null;
  bool get canEditInjection => _canEdit && showsInjectionSettings;
  bool get canEditEntries => _canEdit && isSession;
  String? get error => _error;
  bool get hasPendingRetry => _pendingWrite != null;
  MemorySettings get settings => _settings;
  List<MemoryEntry> get entries => _entries;
  MemorySummaryDraft? get summaryDraft => _summaryDraft;
  String get summaryText => _summaryText;
  String? get summaryError => _summaryError;
  ChatFailureKind? get summaryFailure => _summaryFailure;
  bool get generatingSummary => _summaryOperation != null && _summaryDraft == null;
  bool get savingSummary => _savingSummary;
  bool get canSaveSummary =>
      canEditEntries && _summaryDraft != null && _summaryText.trim().isNotEmpty;

  Future<void> load() async {
    if (_disposed || _retired || _loading || _resetting || _savingSummary) return;
    _loading = true;
    _error = null;
    _pendingWrite = null;
    _pendingFailure = null;
    _notify();
    try {
      await _writes;
      if (_disposed || _retired) return;
      final id = sessionId;
      final repository = _repository;
      if (id == null) {
        _settings = _validated(await repository.loadSettings());
      } else {
        if (!isValidMemorySessionId(id)) {
          throw const FormatException('Invalid session id');
        }
        if (repository is SessionMemoryRepository) {
          final session = await repository.loadSessionMemory(id);
          final injection = session.injectionSettings;
          _settings = _validated(
            injection?.toMemorySettings() ?? await repository.loadSettings(),
          );
          _hasSessionOverride = injection != null;
          _entries = List.unmodifiable(session.entries);
        } else {
          _entries = List.unmodifiable(await repository.loadEntries(id));
        }
      }
      _hasData = true;
      _error = null;
    } catch (_) {
      _hasData = false;
      _error = isSession ? '读取会话记忆失败。' : '读取记忆设置失败。';
    } finally {
      _loading = false;
      _notify();
    }
  }

  MemorySettings _validated(MemorySettings settings) {
    if (!settings.isValid) {
      throw const FormatException('Invalid memory settings');
    }
    return settings;
  }

  void previewSettings(MemorySettings next) {
    if (!canEditInjection) return;
    _settings = next;
    _notify();
  }

  Future<void> saveSettings(MemorySettings next) async {
    if (!canEditInjection) return;
    final id = sessionId;
    final repository = _repository;
    if (id == null) {
      _settings = next;
      final saved = _save(
        () => repository.saveSettings(next),
        '保存记忆设置失败。',
      );
      _notify();
      await saved;
    } else if (repository is SessionMemoryRepository) {
      _settings = next;
      _hasSessionOverride = true;
      final saved = _save(
        () => repository.saveSessionInjectionSettings(id, next.injectionSettings),
        '保存会话设置失败。',
      );
      _notify();
      await saved;
    }
  }

  Future<void> resetSessionSettings() async {
    final id = sessionId;
    final repository = _repository;
    if (!canEditInjection ||
        !_hasSessionOverride ||
        id == null ||
        repository is! SessionMemoryRepository) {
      return;
    }
    _resetting = true;
    final saved = _save(
      () => repository.saveSessionInjectionSettings(id, null),
      '恢复默认设置失败。',
    );
    _notify();
    await saved;
    _resetting = false;
    if (_error == null) {
      await load();
    } else {
      _notify();
    }
  }

  Future<void> saveEntries(List<MemoryEntry> next) async {
    final id = sessionId;
    if (!canEditEntries || id == null) return;
    final entries = List<MemoryEntry>.unmodifiable(next);
    _entries = entries;
    final saved = _save(
      () => _repository.saveEntries(id, entries),
      _entrySaveFailure,
    );
    _notify();
    await saved;
  }

  Future<void> generateSummary(StartMemorySummary start) async {
    if (!canEditEntries || _summaryOperation != null) return;
    _clearSummary();
    final operation = start();
    _summaryOperation = operation;
    _notify();
    if (operation == null) return;
    try {
      final draft = await operation.result;
      if (!identical(_summaryOperation, operation)) return;
      if (draft == null) {
        _clearSummary();
        _summaryError = _summaryStale;
      } else {
        _summaryDraft = draft;
        _summaryText = draft.content;
      }
    } catch (failure) {
      if (!identical(_summaryOperation, operation)) return;
      _clearSummary();
      if (failure is MemorySummaryIssue) {
        _summaryError = switch (failure) {
          MemorySummaryIssue.settingsUnavailable => '读取记忆设置失败。',
          MemorySummaryIssue.noTurns => '没有可用的已完成回合。',
          MemorySummaryIssue.disabledByLimit => '短期保留轮次为 0。请在工坊调整后重试。',
          MemorySummaryIssue.contextTooSmall => '摘要放不下最近一轮。请缩短摘要指令或增大上下文窗口。',
        };
      } else {
        _summaryFailure = failure is ChatFailure
            ? failure.kind
            : ChatFailureKind.request;
      }
    } finally {
      _notify();
    }
  }

  void editSummary(String text) {
    if (_summaryDraft == null || _savingSummary) return;
    _summaryText = text;
    _summaryError = null;
    _notify();
  }

  Future<void> saveSummary() async {
    final draft = _summaryDraft;
    final operation = _summaryOperation;
    if (!canSaveSummary || draft == null || operation == null) return;
    final entry = MemoryEntry(
      id: 'mem-${newOpaqueId()}',
      content: _summaryText.trim(),
      createdAt: DateTime.now().toUtc(),
      turnRange: draft.turnRange,
    );
    if (!entry.isValid) {
      _summaryError = '摘要无法保存。请缩短正文后重试。';
      _notify();
      return;
    }

    _savingSummary = true;
    final settled = Completer<void>();
    _summarySave = settled.future;
    _summaryError = null;
    _notify();
    try {
      await _writes;
      if (_error != null || !identical(_summaryOperation, operation)) return;
      final next = List<MemoryEntry>.unmodifiable([entry, ..._entries]);
      final saved = await operation.saveEntries(next);
      if (!identical(_summaryOperation, operation)) return;
      _clearSummary();
      if (saved) {
        _entries = next;
      } else {
        _summaryError = _summaryStale;
      }
    } catch (_) {
      if (identical(_summaryOperation, operation)) {
        _summaryError = _entrySaveFailure;
      }
    } finally {
      _savingSummary = false;
      _summarySave = null;
      settled.complete();
      _notify();
    }
  }

  void cancelSummary({bool notify = true}) {
    _clearSummary();
    if (notify) _notify();
  }

  void _clearSummary() {
    final operation = _summaryOperation;
    _summaryOperation = null;
    _summaryDraft = null;
    _summaryText = '';
    _summaryError = null;
    _summaryFailure = null;
    operation?.cancel();
  }

  Future<void> retry() async {
    final write = _pendingWrite;
    final failure = _pendingFailure;
    if (write == null || failure == null) {
      await load();
      return;
    }
    if (_disposed ||
        _paused ||
        _retired ||
        _loading ||
        _resetting ||
        _savingSummary) return;
    _error = null;
    _pendingWrite = null;
    _pendingFailure = null;
    final saved = _save(write, failure);
    _notify();
    await saved;
  }

  Future<void> _save(Future<void> Function() write, String failure) {
    _writes = _writes.then((_) async {
      try {
        await write();
        _pendingWrite = null;
        _pendingFailure = null;
      } catch (_) {
        _pendingWrite = write;
        _pendingFailure = failure;
        _error = failure;
        _notify();
      }
    });
    return _writes;
  }

  @override
  void pauseForBackup() {
    _paused = true;
    _clearSummary();
    _notify();
  }

  @override
  Future<void> drainForBackup() async {
    // 摘要保存不经过普通设置队列，必须一起等到已接收的写入结束。
    await Future.wait<void>([_writes, ?_summarySave]);
    if (_pendingWrite != null) {
      throw StateError('记忆设置仍有未保存的修改');
    }
  }

  @override
  Future<void> resumeAfterBackup() async {
    if (_retired) throw StateError('记忆设置写入者已经退役');
    if (_disposed) return;
    _paused = false;
    _notify();
  }

  @override
  void retireAfterRestore() {
    _paused = true;
    _retired = true;
    _clearSummary();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cancelSummary(notify: false);
    super.dispose();
  }
}
