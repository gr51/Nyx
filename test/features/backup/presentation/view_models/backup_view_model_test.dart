// 验证备份界面状态、互斥、取消、恢复静默顺序与提交后重建失败语义。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/backup/domain/backup_preview.dart';
import 'package:nyx/features/backup/domain/backup_repository.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_usage.dart';
import 'package:nyx/features/backup/presentation/view_models/backup_view_model.dart';

final class _Repository implements BackupRepository {
  final events = <String>[];
  Completer<List<BackupSectionUsage>>? measurement;
  bool cancelled = false;
  bool fail = false;
  bool discarded = false;
  bool restoreResult = true;
  bool throwRestore = false;
  Completer<bool>? pendingRestore;
  @override
  Map<BackupSection, int> get skippedEntries => const {BackupSection.characters: 2};
  @override
  Future<List<BackupSectionUsage>> measure() async {
    final pending = measurement;
    if (pending != null) {
      return pending.future;
    }
    return const [];
  }
  @override
  Future<BackupExportOutcome> export(Set<BackupSection> sections) async {
    if (fail) {
      throw const BackupFailure(BackupFailureKind.unavailable);
    }
    return cancelled ? BackupExportOutcome.cancelled : BackupExportOutcome.saved;
  }
  @override
  Future<BackupPreview?> pickAndPreview({void Function()? onPicked}) async {
    if (cancelled) {
      return null;
    }
    onPicked?.call();
    return BackupPreview(createdAt: DateTime.utc(2026), sections: const [], availableSections: {BackupSection.personas});
  }
  @override
  Future<bool> restore(Set<BackupSection> sections) async {
    events.add('restore');
    if (throwRestore) {
      throw const BackupFailure(BackupFailureKind.storage);
    }
    final pending = pendingRestore;
    if (pending != null) {
      return pending.future;
    }
    return restoreResult;
  }
  @override
  void discardPreview() { discarded = true; }
}

void main() {
  test('picking and previewing phases precede idle; restoration quiesces before publishing', () async {
    final repository = _Repository();
    final vm = BackupViewModel(repository: repository,
      quiesce: () async {
        repository.events.add('quiesce');
        return () async { repository.events.add('resume'); };
      },
      onResume: () async { repository.events.add('resume-fallback'); },
      onRestored: () { repository.events.add('rebuilt'); });
    addTearDown(vm.dispose);
    final phases = <BackupPhase>[];
    vm.addListener(() { phases.add(vm.phase); });
    expect(await vm.pickRestore(), isTrue);
    expect(phases, [BackupPhase.picking, BackupPhase.previewing, BackupPhase.idle]);
    expect(await vm.restore({BackupSection.models}), isFalse);
    expect(repository.events, isEmpty);
    expect(await vm.restore({BackupSection.personas}), isTrue);
    expect(repository.events, ['quiesce', 'restore', 'rebuilt', 'resume']);
    expect(vm.preview, isNull);
    expect(vm.failure, isNull);
    expect(vm.restoreCommitted, isTrue);
    expect(vm.busy, isFalse);
    expect(vm.canClose, isTrue);
    expect(vm.skippedEntries[BackupSection.characters], 2);
  });

  test('busy operation is rejected and failure clears when next operation begins', () async {
    final repository = _Repository()..measurement = Completer<List<BackupSectionUsage>>();
    final vm = BackupViewModel(repository: repository,
      quiesce: () async => () async {}, onResume: () async {}, onRestored: () {});
    addTearDown(vm.dispose);
    final measuring = vm.loadUsage();
    expect(vm.phase, BackupPhase.measuring);
    expect(vm.busy, isTrue);
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.failed);
    expect(vm.failure?.kind, BackupFailureKind.busy);
    repository.measurement!.complete(const []);
    await measuring;
    repository.fail = true;
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.failed);
    expect(vm.failure?.kind, BackupFailureKind.unavailable);
    repository.fail = false;
    repository.cancelled = true;
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.cancelled);
    expect(vm.failure, isNull);
    expect(await vm.pickRestore(), isFalse);
    expect(vm.preview, isNull);
  });

  test('failed quiesce prevents restore; rebuild failure cannot undo committed result', () async {
    final repository = _Repository();
    var resumedAfterFailedQuiesce = false;
    final vm = BackupViewModel(repository: repository,
      quiesce: () async { throw StateError('Synthetic failure'); },
      onResume: () async { resumedAfterFailedQuiesce = true; },
      onRestored: () {});
    addTearDown(vm.dispose);
    await vm.pickRestore();
    expect(await vm.restore({BackupSection.personas}), isFalse);
    expect(repository.events, isEmpty);
    expect(resumedAfterFailedQuiesce, isTrue);
    final committed = BackupViewModel(repository: repository,
      quiesce: () async => () async {},
      onResume: () async {},
      onRestored: () { throw StateError('Synthetic failure'); });
    addTearDown(committed.dispose);
    await committed.pickRestore();
    expect(await committed.restore({BackupSection.personas}), isTrue);
    expect(committed.failure?.kind, BackupFailureKind.storage);
    expect(committed.restoreCommitted, isTrue);
    expect(committed.rebuildFailed, isTrue);
    expect(committed.canClose, isFalse);
    expect(await committed.restore({BackupSection.personas}), isFalse);
    committed.discardPreview();
    expect(repository.discarded, isTrue);
  });

  test('write lease is released after failed replacement and false outcomes', () async {
    final repository = _Repository()..restoreResult = false;
    final events = <String>[];
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async {
        events.add('quiesced');
        return () async { events.add('released'); };
      },
      onResume: () async { events.add('fallback-resumed'); },
      onRestored: () {},
    );
    addTearDown(vm.dispose);
    await vm.pickRestore();
    expect(await vm.restore({BackupSection.personas}), isFalse);
    expect(events, ['quiesced', 'released']);
    expect(vm.busy, isFalse);
    expect(vm.restoreCommitted, isFalse);
  });

  test('write lease is released after a thrown publish failure', () async {
    final repository = _Repository()..throwRestore = true;
    final events = <String>[];
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async {
        events.add('quiesced');
        return () async { events.add('released'); };
      },
      onResume: () async { events.add('fallback-resumed'); },
      onRestored: () {},
    );
    addTearDown(vm.dispose);
    await vm.pickRestore();
    expect(await vm.restore({BackupSection.personas}), isFalse);
    expect(events, ['quiesced', 'restore', 'released']);
    expect(vm.failure?.kind, BackupFailureKind.storage);
    expect(vm.busy, isFalse);
    expect(vm.restoreCommitted, isFalse);
  });

  test('disposing during a restore still releases the write lease after it settles', () async {
    final repository = _Repository()..pendingRestore = Completer<bool>();
    final events = <String>[];
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async {
        events.add('quiesced');
        return () async { events.add('released'); };
      },
      onResume: () async { events.add('fallback-resumed'); },
      onRestored: () {},
    );
    await vm.pickRestore();
    final restoring = vm.restore({BackupSection.personas});
    expect(vm.busy, isTrue);
    vm.dispose();
    expect(repository.discarded, isFalse);
    repository.pendingRestore!.complete(false);
    expect(await restoring, isFalse);
    expect(events, ['quiesced', 'released']);
    expect(repository.discarded, isTrue);
  });

  test('a repeatedly failing lease uses the shell resume fallback and can retry it', () async {
    final repository = _Repository()..restoreResult = false;
    var releaseAttempts = 0;
    var resumeAttempts = 0;
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => () async {
        releaseAttempts += 1;
        throw StateError('Synthetic release failure');
      },
      onResume: () async {
        resumeAttempts += 1;
        if (resumeAttempts < 3) {
          throw StateError('Synthetic resume failure');
        }
      },
      onRestored: () {},
    );
    addTearDown(vm.dispose);
    await vm.pickRestore();
    expect(await vm.restore({BackupSection.personas}), isFalse);
    expect(releaseAttempts, 2);
    expect(resumeAttempts, 2);
    expect(vm.resumeFailed, isTrue);
    expect(vm.canClose, isFalse);
    expect(await vm.retryResume(), isTrue);
    expect(resumeAttempts, 3);
    expect(vm.resumeFailed, isFalse);
    expect(vm.canClose, isTrue);
  });
}
