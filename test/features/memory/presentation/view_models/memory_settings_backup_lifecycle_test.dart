// 验证记忆写入者冻结排空、失败恢复与旧页面退役后的写入边界。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';
import 'package:nyx/features/memory/domain/models/memory_summary_draft.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/view_models/memory_settings_view_model.dart';

void main() {
  test('pause rejects new edits and drain waits for an accepted settings save', () async {
    final repository = _MemoryRepository();
    final model = MemorySettingsViewModel(repository);
    addTearDown(model.dispose);
    await model.load();
    final hold = repository.hold = Completer<void>();
    final save = model.saveSettings(const MemorySettings(shortTermLimit: 11));
    await repository.entered.future;

    model.pauseForBackup();
    expect(model.canEditInjection, isFalse);
    await model.saveSettings(const MemorySettings(shortTermLimit: 12));
    var drained = false;
    final drain = model.drainForBackup().then((_) => drained = true);
    await Future<void>.value();
    expect(drained, isFalse);
    expect(repository.settingsSaves, 1);

    hold.complete();
    await save;
    await drain;
    expect(repository.settings.shortTermLimit, 11);
    await model.resumeAfterBackup();
    expect(model.canEditInjection, isTrue);
  });

  test('a failed save blocks backup and can only retry after resume', () async {
    final repository = _MemoryRepository()..failSave = true;
    final model = MemorySettingsViewModel(repository);
    addTearDown(model.dispose);
    await model.load();
    await model.saveSettings(const MemorySettings(shortTermLimit: 10));
    model.pauseForBackup();
    await expectLater(model.drainForBackup(), throwsStateError);
    repository.failSave = false;
    await model.retry();
    expect(repository.settingsSaves, 1);

    await model.resumeAfterBackup();
    await model.retry();
    expect(repository.settingsSaves, 2);
    expect(repository.settings.shortTermLimit, 10);
    await model.drainForBackup();
  });

  test('drain includes the separate accepted summary save', () async {
    final repository = _MemoryRepository();
    final model = MemorySettingsViewModel(repository, sessionId: 'session-one');
    addTearDown(model.dispose);
    await model.load();
    final entered = Completer<void>();
    final hold = Completer<bool>();
    var cancelled = false;
    await model.generateSummary(() => MemorySummaryOperation(
      result: Future.value(const MemorySummaryDraft(
        content: '已确认的摘要',
        turnRange: (from: 'turn-one', to: 'turn-one'),
        firstTurn: 1,
        lastTurn: 1,
      )),
      cancel: () => cancelled = true,
      saveEntries: (_) {
        entered.complete();
        return hold.future;
      },
    ));
    final save = model.saveSummary();
    await entered.future;
    model.pauseForBackup();
    expect(cancelled, isTrue);
    var drained = false;
    final drain = model.drainForBackup().then((_) => drained = true);
    await Future<void>.value();
    expect(drained, isFalse);
    hold.complete(true);
    await save;
    await drain;
    expect(model.summaryDraft, isNull);
  });

  test('retired page never resumes or writes its old settings', () async {
    final repository = _MemoryRepository();
    final model = MemorySettingsViewModel(repository);
    addTearDown(model.dispose);
    await model.load();
    model.pauseForBackup();
    await model.drainForBackup();
    model.retireAfterRestore();
    await model.saveSettings(const MemorySettings(shortTermLimit: 1));
    await expectLater(model.resumeAfterBackup(), throwsStateError);
    expect(repository.settingsSaves, 0);
    expect(model.canEditInjection, isFalse);
  });
}

final class _MemoryRepository implements MemoryRepository {
  MemorySettings settings = const MemorySettings();
  final entered = Completer<void>();
  Completer<void>? hold;
  bool failSave = false;
  int settingsSaves = 0;

  @override
  Future<MemorySettings> loadSettings() async => settings;

  @override
  Future<void> saveSettings(MemorySettings next) async {
    settingsSaves++;
    if (!entered.isCompleted) entered.complete();
    await hold?.future;
    if (failSave) throw StateError('write failed');
    settings = next;
  }

  @override
  Future<List<MemoryEntry>> loadEntries(String sessionId) async => const [];

  @override
  Future<void> saveEntries(String sessionId, List<MemoryEntry> entries) async {}
}
