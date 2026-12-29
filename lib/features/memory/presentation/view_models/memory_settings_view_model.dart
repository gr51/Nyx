// 管理工坊与会话记忆设置、条目写入和待用户确认的摘要草稿。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/domain/models/chat_failure.dart';

import '../../domain/models/memory_entry.dart';
import '../../domain/models/memory_settings.dart';
import '../../domain/models/memory_summary_draft.dart';
import '../../domain/repositories/memory_repository.dart';
import '../../domain/services/memory_injector.dart';
import '../../domain/services/memory_vector_indexer.dart';

enum _MemoryWriteScope { settings, entries, characterEntries }

final class _MemoryWrite {
  _MemoryWrite(this.scope, this.run, this.failure);

  final _MemoryWriteScope scope;
  final Future<void> Function() run;
  final String failure;
  bool failed = false;
}

final class MemorySettingsViewModel extends ChangeNotifier
    implements BackupWriterLifecycleOwner {
  MemorySettingsViewModel(
    this._repository, {
    this.sessionId,
    this.characterId,
    this.memoryVectors,
  });

  static const maxEntries = MemoryInjector.maxEntries;
  static const _entrySaveFailure = '保存会话记忆条目失败。';
  static const _characterEntrySaveFailure = '保存角色跨会话记忆失败。';
  static const _characterForgetFailure = '清除角色跨会话记忆失败。';
  static const _summaryStale = '对话已变化，请重新生成摘要。';

  static String? validateEntryContent(String content) {
    final trimmed = content.trim();
    if (trimmed.isEmpty) return '请填写记忆内容';
    if (utf8.encode(trimmed).length > MemoryEntry.maxContentBytes) {
      return '单条记忆内容不能超过 64 KB';
    }
    return null;
  }

  static bool _areEntriesValid(List<MemoryEntry> entries) {
    if (entries.length > maxEntries) return false;
    final seen = <String>{};
    for (final entry in entries) {
      if (!entry.isValid || !seen.add(entry.id)) return false;
    }
    return true;
  }

  final MemoryRepository _repository;
  final MemoryVectorIndexer? memoryVectors;
  final String? sessionId;
  final String? characterId;
  Future<void> _writes = Future<void>.value();
  final _writeOwners = <_MemoryWriteScope, _MemoryWrite>{};
  final _promotingEntryIds = <String>{};
  bool _disposed = false;
  bool _paused = false;
  bool _retired = false;
  bool _loading = false;
  bool _hasData = false;
  bool _resetting = false;
  bool _retrying = false;
  bool _hasSessionOverride = false;
  String? _loadError;
  String? _characterLoadError;
  _MemoryWrite? get _pendingWrite =>
      _writeOwners.values.where((write) => write.failed).firstOrNull;
  MemorySettings _settings = const MemorySettings();
  List<MemoryEntry> _entries = const [];
  List<MemoryEntry> _characterEntries = const [];
  MemorySummaryOperation? _summaryOperation;
  MemorySummaryDraft? _summaryDraft;
  String _summaryText = '';
  String? _summaryError;
  ChatFailureKind? _summaryFailure;
  bool _savingSummary = false;
  bool _summarySaveFailed = false;
  Future<void>? _summarySave;

  bool get isSession => sessionId != null;
  bool get supportsCharacterMemory =>
      characterId != null &&
      isValidMemoryCharacterId(characterId!) &&
      _repository is CharacterMemoryRepository;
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
      !_retrying &&
      !_savingSummary &&
      error == null;
  bool get canEditInjection => _canEdit && showsInjectionSettings;
  bool get canEditEntries => _canEdit && isSession;
  bool get canEditCharacterEntries =>
      _canEdit && supportsCharacterMemory && _characterLoadError == null;
  bool get canResetCorruptedCharacterMemory =>
      _hasData &&
      !_disposed &&
      !_paused &&
      !_retired &&
      !_loading &&
      !_resetting &&
      !_retrying &&
      !_savingSummary &&
      supportsCharacterMemory &&
      _characterLoadError != null &&
      !_writeOwners.containsKey(_MemoryWriteScope.characterEntries);
  bool isPromotingEntry(String entryId) => _promotingEntryIds.contains(entryId);
  String? get error => _pendingWrite?.failure ?? _loadError;
  String? get characterLoadError => _characterLoadError;
  bool get hasPendingRetry => _pendingWrite != null;
  bool get hasUnresolvedSave => hasPendingRetry || _summarySaveFailed;
  bool get hasWritesInFlight =>
      _savingSummary ||
      _resetting ||
      _retrying ||
      _writeOwners.values.any((write) => !write.failed);
  MemorySettings get settings => _settings;
  List<MemoryEntry> get entries => _entries;
  List<MemoryEntry> get characterEntries => _characterEntries;
  MemorySummaryDraft? get summaryDraft => _summaryDraft;
  String get summaryText => _summaryText;
  String? get summaryError => _summaryError;
  ChatFailureKind? get summaryFailure => _summaryFailure;
  bool get generatingSummary => _summaryOperation != null && _summaryDraft == null;
  bool get savingSummary => _savingSummary;
  bool get canSaveSummary =>
      canEditEntries && _summaryDraft != null && _summaryText.trim().isNotEmpty;

  Future<void> load() async {
    if (_disposed ||
        _retired ||
        _loading ||
        _resetting ||
        _retrying ||
        _savingSummary ||
        hasPendingRetry) {
      return;
    }
    _loading = true;
    _loadError = null;
    _characterLoadError = null;
    _notify();
    try {
      await _writes;
      // 排队写入可能刚刚失败，不能用磁盘旧值覆盖待重试的编辑。
      if (_disposed || _retired || hasPendingRetry) return;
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
      if (supportsCharacterMemory) {
        try {
          _characterEntries = List.unmodifiable(
            await (repository as CharacterMemoryRepository)
                .loadCharacterEntries(characterId!),
          );
          _characterLoadError = null;
        } catch (_) {
          // 角色跨会话记忆读取失败时仅隔离该分区，不阻塞会话条目、注入设置与摘要。
          _characterEntries = const [];
          _characterLoadError = '读取角色跨会话记忆失败。';
        }
      } else {
        _characterEntries = const [];
        _characterLoadError = null;
      }
      _hasData = true;
    } catch (_) {
      _hasData = false;
      _loadError = isSession ? '读取会话记忆失败。' : '读取记忆设置失败。';
    } finally {
      _loading = false;
      _notify();
    }
  }

  /// 独立重试读取角色跨会话记忆，不影响会话条目与注入设置。
  Future<void> reloadCharacterEntries() async {
    final charId = characterId;
    final repository = _repository;
    if (_disposed ||
        _retired ||
        _loading ||
        !supportsCharacterMemory ||
        charId == null ||
        repository is! CharacterMemoryRepository ||
        _writeOwners.containsKey(_MemoryWriteScope.characterEntries)) {
      return;
    }
    try {
      await _writes;
      if (_disposed ||
          _retired ||
          _writeOwners.containsKey(_MemoryWriteScope.characterEntries)) {
        return;
      }
      _characterEntries = List.unmodifiable(
        await repository.loadCharacterEntries(charId),
      );
      _characterLoadError = null;
    } catch (_) {
      _characterEntries = const [];
      _characterLoadError = '读取角色跨会话记忆失败。';
    } finally {
      _notify();
    }
  }

  /// 后台自动摘要写入后静默刷新条目；本页有未完成或失败的写入时保留本地编辑。
  Future<void> refreshEntries() async {
    final id = sessionId;
    if (id == null || !_hasData || !_canEdit || _writeOwners.isNotEmpty) return;
    try {
      final entries = await _repository.loadEntries(id);
      if (!_canEdit || _writeOwners.isNotEmpty) return;
      _entries = List.unmodifiable(entries);
      _notify();
    } catch (_) {
      // 刷新失败不影响已显示的条目；下次进入页面会重新读取。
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
        _MemoryWrite(
          _MemoryWriteScope.settings,
          () => repository.saveSettings(next),
          '保存记忆设置失败。',
        ),
      );
      _notify();
      await saved;
    } else if (repository is SessionMemoryRepository) {
      _settings = next;
      _hasSessionOverride = true;
      final saved = _save(
        _MemoryWrite(
          _MemoryWriteScope.settings,
          () => repository.saveSessionInjectionSettings(
            id,
            next.injectionSettings,
          ),
          '保存会话设置失败。',
        ),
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
      _MemoryWrite(
        _MemoryWriteScope.settings,
        () async {
          await repository.saveSessionInjectionSettings(id, null);
          if (_disposed || _retired) return;
          // 回读与写入一起排队和重试，只更新注入设置，不覆盖条目编辑。
          final defaults = _validated(await repository.loadSettings());
          if (_disposed || _retired) return;
          _settings = defaults;
          _hasSessionOverride = false;
        },
        '恢复默认设置失败。',
      ),
    );
    _notify();
    try {
      await saved;
    } finally {
      _resetting = false;
      _notify();
    }
  }

  Future<void> saveEntries(List<MemoryEntry> next) async {
    await _saveEntriesTracked(next);
  }

  Future<bool> _saveEntriesTracked(List<MemoryEntry> next) async {
    final id = sessionId;
    if (!canEditEntries || id == null || !_areEntriesValid(next)) {
      return false;
    }
    final entries = List<MemoryEntry>.unmodifiable(next);
    _entries = entries;
    final write = _MemoryWrite(
      _MemoryWriteScope.entries,
      () => _repository.saveEntries(id, entries),
      _entrySaveFailure,
    );
    final saved = _save(write);
    _notify();
    await saved;
    return !_disposed && !_retired && !write.failed;
  }

  Future<void> saveCharacterEntries(List<MemoryEntry> next) async {
    await _saveCharacterEntriesTracked(next);
  }

  Future<bool> _saveCharacterEntriesTracked(List<MemoryEntry> next) async {
    final charId = characterId;
    final repository = _repository;
    if (!canEditCharacterEntries ||
        charId == null ||
        repository is! CharacterMemoryRepository ||
        !_areEntriesValid(next)) {
      return false;
    }
    final previousIds = {for (final item in _characterEntries) item.id};
    final nextIds = {for (final item in next) item.id};
    final removedIds = previousIds.difference(nextIds);
    final entries = List<MemoryEntry>.unmodifiable(next);
    _characterEntries = entries;
    final write = _MemoryWrite(
      _MemoryWriteScope.characterEntries,
      () async {
        await repository.saveCharacterEntries(charId, entries);
        if (entries.isEmpty) {
          await _purgeCharacterVectors(charId);
        } else if (removedIds.isNotEmpty) {
          await _purgeCharacterEntryVectors(charId, removedIds);
        }
      },
      _characterEntrySaveFailure,
    );
    final saved = _save(write);
    _notify();
    await saved;
    return !_disposed && !_retired && !write.failed;
  }

  Future<void> _purgeCharacterVectors(String charId) async {
    final indexer = memoryVectors;
    if (indexer == null) return;
    try {
      await indexer.purgeCharacterMemories(charId);
    } catch (_) {
      // 派生向量库不可用时不影响本地侧车文档的物理遗忘。
    }
  }

  Future<void> _purgeCharacterEntryVectors(
    String charId,
    Set<String> entryIds,
  ) async {
    final indexer = memoryVectors;
    if (indexer == null || entryIds.isEmpty) return;
    try {
      await indexer.purgeCharacterMemoryEntries(charId, entryIds);
    } catch (_) {
      // 派生向量库不可用时不影响本地侧车文档的条目删除。
    }
  }

  /// 物理遗忘该角色的全部跨会话记忆条目，删除本地侧车文档与派生向量分块。
  /// 当侧车文件损坏导致读取失败时同样允许执行，以清空重建本地存储。
  Future<bool> forgetAllCharacterEntries() async {
    final charId = characterId;
    final repository = _repository;
    if (!(canEditCharacterEntries || canResetCorruptedCharacterMemory) ||
        charId == null ||
        repository is! CharacterMemoryRepository) {
      return false;
    }
    _characterEntries = const [];
    final write = _MemoryWrite(
      _MemoryWriteScope.characterEntries,
      () async {
        await repository.deleteCharacterMemory(charId);
        await _purgeCharacterVectors(charId);
        if (!_disposed && !_retired) {
          _characterLoadError = null;
        }
      },
      _characterForgetFailure,
    );
    final saved = _save(write);
    _notify();
    await saved;
    return !_disposed && !_retired && !write.failed;
  }

  /// 将当前会话记忆条目升格为角色跨会话记忆。
  /// 先落盘角色记忆，成功后再从会话记忆移除，避免写入失败时丢条目或重复升格。
  Future<bool> promoteEntryToCharacter(String entryId) async {
    if (!canEditEntries ||
        !canEditCharacterEntries ||
        _promotingEntryIds.contains(entryId) ||
        _characterEntries.length >= maxEntries) {
      return false;
    }
    final index = _entries.indexWhere((item) => item.id == entryId);
    if (index < 0) return false;
    final source = _entries[index];
    final hasSameId = _characterEntries.any((item) => item.id == source.id);
    final promoted = MemoryEntry(
      id: hasSameId ? 'cmem-${newOpaqueId()}' : source.id,
      content: source.content,
      createdAt: source.createdAt,
      enabled: source.enabled,
      pinned: source.pinned,
    );
    if (!promoted.isValid) return false;
    _promotingEntryIds.add(entryId);
    _notify();
    try {
      final promotedSaved = await _saveCharacterEntriesTracked([
        promoted,
        ..._characterEntries,
      ]);
      if (!promotedSaved || _disposed || _retired) {
        return false;
      }
      if (!canEditEntries) return false;
      if (!_entries.any((item) => item.id == entryId)) return true;
      final remaining = _entries.where((item) => item.id != entryId).toList();
      return await _saveEntriesTracked(remaining);
    } finally {
      _promotingEntryIds.remove(entryId);
      _notify();
    }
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
      if (error != null || !identical(_summaryOperation, operation)) return;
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
        _summarySaveFailed = true;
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
    _summarySaveFailed = false;
    _summaryText = '';
    _summaryError = null;
    _summaryFailure = null;
    operation?.cancel();
  }

  Future<void> retry() async {
    if (_disposed ||
        _paused ||
        _retired ||
        _loading ||
        _resetting ||
        _retrying ||
        _savingSummary) {
      return;
    }
    final write = _pendingWrite;
    if (write == null) {
      if (_loadError != null) await load();
      return;
    }
    _retrying = true;
    write.failed = false;
    _notify();
    try {
      await _save(write);
    } finally {
      _retrying = false;
      _notify();
    }
  }

  Future<void> _save(_MemoryWrite write) {
    // 同类写入包含完整快照；旧任务不能覆盖最新任务的状态，异类失败各自保留。
    _writeOwners[write.scope] = write;
    _writes = _writes.then((_) async {
      try {
        await write.run();
        if (identical(_writeOwners[write.scope], write)) {
          _writeOwners.remove(write.scope);
          _notify();
        }
      } catch (_) {
        write.failed = true;
        if (identical(_writeOwners[write.scope], write)) {
          _notify();
        }
      }
    });
    return _writes;
  }

  @override
  void pauseForBackup() {
    _paused = true;
    _clearSummary();
    _notifyOutsideBuild();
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
    _notifyOutsideBuild();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _notifyOutsideBuild() {
    if (_disposed) return;
    try {
      final scheduler = SchedulerBinding.instance;
      if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        scheduler.addPostFrameCallback((_) {
          if (!_disposed) _notify();
        });
        return;
      }
    } on AssertionError {
      // 纯 Dart 环境未初始化 SchedulerBinding 时直接同步通知。
    }
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    cancelSummary(notify: false);
    super.dispose();
  }
}
