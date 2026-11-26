// 验证备份界面状态、互斥、取消、恢复静默顺序与提交后重建失败语义。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/backup/domain/backup_preview.dart';
import 'package:nyx/features/backup/domain/backup_repository.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_usage.dart';
import 'package:nyx/features/backup/presentation/services/backup_lifecycle_coordinator.dart';
import 'package:nyx/features/backup/presentation/view_models/backup_view_model.dart';

final class _Repository implements BackupRepository {
  final events = <String>[];
  Completer<List<BackupSectionUsage>>? measurement;
  bool cancelled = false;
  bool fail = false;
  bool discarded = false;
  bool restoreResult = true;
  bool throwRestore = false;
  Completer<BackupExportOutcome>? saveExport;
  Completer<void>? saveStarted;
  bool failPreparationCleanup = false;
  bool exportCancelled = false;
  bool failCleanup = false;
  bool failPlatformSave = false;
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
  Future<PreparedBackupExport> prepareExport(Set<BackupSection> sections) async {
    if (fail) {
      throw const BackupFailure(BackupFailureKind.unavailable);
    }
    events.add('prepared');
    return _PreparedExport(this);
  }
  @override
  Future<void> cleanupExports() async {
    if (failPreparationCleanup) {
      throw StateError('cleanup failed');
    }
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

final class _Lease implements BackupWriterLease {
  _Lease(this.onRelease, {this.onCommit});

  final Future<void> Function() onRelease;
  final void Function()? onCommit;

  @override
  Future<void> release() => onRelease();

  @override
  void commitReplacement() => onCommit?.call();
}

BackupWriterLease _lease(Future<void> Function() onRelease) => _Lease(onRelease);

final class _Writer implements BackupWriterLifecycleOwner {
  bool paused = false;
  bool retired = false;
  int resumes = 0;

  @override
  void pauseForBackup() { paused = true; }

  @override
  Future<void> drainForBackup() async {}

  @override
  Future<void> resumeAfterBackup() async {
    resumes++;
    paused = false;
  }

  @override
  void retireAfterRestore() { retired = true; }
}

final class _PreparedExport implements PreparedBackupExport {
  _PreparedExport(this.repository);
  final _Repository repository;
  @override
  Future<BackupExportOutcome> save() async {
    repository.events.add('platform-save');
    if (repository.failPlatformSave) {
      throw StateError('platform save failed');
    }
    repository.saveStarted?.complete();
    final pending = repository.saveExport;
    if (pending != null) {
      return pending.future;
    }
    return repository.cancelled || repository.exportCancelled
        ? BackupExportOutcome.cancelled
        : BackupExportOutcome.saved;
  }
  @override
  Future<void> discard() async {
    repository.events.add('cleanup');
    if (repository.failCleanup) {
      throw StateError('cleanup failed');
    }
  }
}

void main() {
  test('picking and previewing phases precede idle; restoration quiesces before publishing', () async {
    final repository = _Repository();
    final vm = BackupViewModel(repository: repository,
      quiesce: () async {
        repository.events.add('quiesce');
        return _lease(() async { repository.events.add('resume'); });
      },
      onResume: () async { repository.events.add('resume-fallback'); },
      onRestored: () async { repository.events.add('rebuilt'); });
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
      quiesce: () async => _lease(() async {}), onResume: () async {}, onRestored: () async {});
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
    expect(repository.events, ['prepared', 'platform-save', 'cleanup']);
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
      onRestored: () async {});
    addTearDown(vm.dispose);
    await vm.pickRestore();
    expect(await vm.restore({BackupSection.personas}), isFalse);
    expect(repository.events, isEmpty);
    expect(resumedAfterFailedQuiesce, isTrue);
    final committed = BackupViewModel(repository: repository,
      quiesce: () async => _lease(() async {}),
      onResume: () async {},
      onRestored: () async { throw StateError('Synthetic failure'); });
    addTearDown(committed.dispose);
    await committed.pickRestore();
    expect(await committed.restore({BackupSection.personas}), isTrue);
    expect(committed.failure?.kind, BackupFailureKind.storage);
    expect(committed.restoreCommitted, isTrue);
    expect(committed.rebuildFailed, isTrue);
    expect(committed.canClose, isFalse);
    expect(await committed.restore({BackupSection.personas}), isFalse);
    expect(await committed.pickRestore(), isFalse);
    expect(await committed.export({BackupSection.personas}), BackupExportOutcome.failed);
    await committed.loadUsage();
    expect(committed.preview, isNull);
    expect(committed.failure?.kind, BackupFailureKind.storage);
    expect(repository.events.where((event) => event == 'restore').length, 1);
    committed.discardPreview();
    expect(repository.discarded, isFalse);
  });

  test('awaits delayed rebuild and holds writes until rebuild then releases', () async {
    final repository = _Repository();
    final rebuild = Completer<void>();
    final rebuildStarted = Completer<void>();
    final events = <String>[];
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async {
        events.add('quiesce');
        return _lease(() async { events.add('release'); });
      },
      onResume: () async { events.add('fallback'); },
      onRestored: () async {
        events.add('rebuild-start');
        rebuildStarted.complete();
        await rebuild.future;
        events.add('rebuild-done');
      },
    );
    addTearDown(vm.dispose);
    await vm.pickRestore();
    final restoring = vm.restore({BackupSection.personas});
    await rebuildStarted.future;
    expect(events, ['quiesce', 'rebuild-start']);
    expect(vm.busy, isTrue);
    expect(vm.canClose, isFalse);
    rebuild.complete();
    expect(await restoring, isTrue);
    expect(events, ['quiesce', 'rebuild-start', 'rebuild-done', 'release']);
    expect(vm.canClose, isTrue);
  });

  test('failed rebuild retries twice without republishing and keeps lease held', () async {
    final repository = _Repository();
    final events = <String>[];
    var rebuildAttempts = 0;
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => _lease(() async { events.add('release'); }),
      onResume: () async { events.add('fallback'); },
      onRestored: () async {
        rebuildAttempts += 1;
        events.add('rebuild-$rebuildAttempts');
        if (rebuildAttempts < 3) {
          throw StateError('fixed error');
        }
      },
    );
    addTearDown(vm.dispose);
    await vm.pickRestore();
    expect(await vm.restore({BackupSection.personas}), isTrue);
    expect(events, ['rebuild-1']);
    expect(vm.restoreCommitted, isTrue);
    expect(vm.rebuildFailed, isTrue);
    expect(vm.canClose, isFalse);
    expect(await vm.retryRebuild(), isFalse);
    expect(vm.rebuildFailed, isTrue);
    expect(await vm.retryRebuild(), isTrue);
    expect(events, ['rebuild-1', 'rebuild-2', 'rebuild-3', 'release']);
    expect(repository.events.where((event) => event == 'restore').length, 1);
    expect(vm.rebuildFailed, isFalse);
    expect(vm.canClose, isTrue);
  });

  test('write lease is released after failed replacement and false outcomes', () async {
    final repository = _Repository()..restoreResult = false;
    final events = <String>[];
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async {
        events.add('quiesced');
        return _lease(() async { events.add('released'); });
      },
      onResume: () async { events.add('fallback-resumed'); },
      onRestored: () async {},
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
        return _lease(() async { events.add('released'); });
      },
      onResume: () async { events.add('fallback-resumed'); },
      onRestored: () async {},
    );
    addTearDown(vm.dispose);
    await vm.pickRestore();
    expect(await vm.restore({BackupSection.personas}), isFalse);
    expect(events, ['quiesced', 'released']);
    expect(repository.events, ['restore']);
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
        return _lease(() async { events.add('released'); });
      },
      onResume: () async { events.add('fallback-resumed'); },
      onRestored: () async {},
    );
    var notifications = 0;
    vm.addListener(() { notifications += 1; });
    await vm.pickRestore();
    final restoring = vm.restore({BackupSection.personas});
    expect(vm.busy, isTrue);
    vm.dispose();
    final notificationsAtDispose = notifications;
    expect(repository.discarded, isFalse);
    repository.pendingRestore!.complete(false);
    expect(await restoring, isFalse);
    expect(events, ['quiesced', 'released']);
    expect(repository.discarded, isTrue);
    expect(notifications, notificationsAtDispose);
  });

  test('disposing after committed rebuild failure leaves the lifecycle owner paused', () async {
    final repository = _Repository();
    var released = false;
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => _lease(() async { released = true; }),
      onResume: () async { released = true; },
      onRestored: () async { throw StateError('rebuild unavailable'); },
    );
    await vm.pickRestore();
    await vm.restore({BackupSection.personas});
    vm.dispose();
    expect(released, isFalse);
    expect(repository.events.where((event) => event == 'restore').length, 1);
  });

  test('a repeatedly failing lease uses the shell resume fallback and can retry it', () async {
    final repository = _Repository()..restoreResult = false;
    var releaseAttempts = 0;
    var resumeAttempts = 0;
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => _lease(() async {
        releaseAttempts += 1;
        throw StateError('Synthetic release failure');
      }),
      onResume: () async {
        resumeAttempts += 1;
        if (resumeAttempts < 3) {
          throw StateError('Synthetic resume failure');
        }
      },
      onRestored: () async {},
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

  test('export releases snapshot lease before platform save and cleans up cancellation', () async {
    final repository = _Repository()..cancelled = true;
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => _lease(() async { repository.events.add('resume'); }),
      onResume: () async {},
      onRestored: () async {},
    );
    addTearDown(vm.dispose);
    final outcome = await vm.export({BackupSection.personas});
    expect(outcome, BackupExportOutcome.cancelled);
    expect(repository.events, ['prepared', 'resume', 'platform-save', 'cleanup']);
  });

  test('failed snapshot releases writers and a later export can retry', () async {
    final repository = _Repository()..fail = true;
    final events = <String>[];
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => _lease(() async { events.add('resume'); }),
      onResume: () async {},
      onRestored: () async {},
    );
    addTearDown(vm.dispose);
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.failed);
    expect(events, ['resume']);
    repository.fail = false;
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.saved);
    expect(events, ['resume', 'resume']);
  });

  test('platform save failure releases snapshot lease and cleans before retry', () async {
    final repository = _Repository()..failPlatformSave = true;
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => _lease(() async { repository.events.add('resume'); }),
      onResume: () async {},
      onRestored: () async {},
    );
    addTearDown(vm.dispose);
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.failed);
    expect(repository.events, [
      'prepared',
      'resume',
      'platform-save',
      'cleanup',
    ]);
    expect(vm.exportCleanupFailed, isFalse);
    repository.failPlatformSave = false;
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.saved);
    expect(repository.events, [
      'prepared',
      'resume',
      'platform-save',
      'cleanup',
      'prepared',
      'resume',
      'platform-save',
      'cleanup',
    ]);
  });

  test('direct constructor call sites use public named arguments and busy is exposed', () {
    final repository = _Repository();
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => _lease(() async {}),
      onResume: () async {},
      onRestored: () async {},
    );
    expect(vm.busy, isFalse);
    vm.dispose();
  });

  test('failed export cleanup remains retryable and blocks another export', () async {
    final repository = _Repository()..failCleanup = true;
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => _lease(() async {}),
      onResume: () async {},
      onRestored: () async {},
    );
    addTearDown(vm.dispose);
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.saved);
    expect(vm.exportCleanupFailed, isTrue);
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.failed);
    expect(await vm.pickRestore(), isFalse);
    await vm.loadUsage();
    expect(vm.usage, isEmpty);
    vm.discardPreview();
    expect(repository.discarded, isFalse);
    expect(vm.canClose, isFalse);
    repository.failCleanup = false;
    expect(await vm.retryExportCleanup(), isTrue);
    expect(vm.exportCleanupFailed, isFalse);
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.saved);
  });
  test('delayed platform dialog holds no snapshot lease', () async {
    final repository = _Repository()
      ..saveExport = Completer<BackupExportOutcome>()
      ..saveStarted = Completer<void>();
    var frozen = false;
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async {
        frozen = true;
        return _lease(() async { frozen = false; });
      },
      onResume: () async {},
      onRestored: () async {},
    );
    addTearDown(vm.dispose);
    final exporting = vm.export({BackupSection.personas});
    await repository.saveStarted!.future;
    expect(frozen, isFalse);
    expect(vm.busy, isTrue);
    repository.saveExport!.complete(BackupExportOutcome.cancelled);
    expect(await exporting, BackupExportOutcome.cancelled);
    expect(repository.events.last, 'cleanup');
  });

  test('failed export release prevents platform save and remains retryable', () async {
    final repository = _Repository();
    var releases = 0;
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => _lease(() async {
        releases++;
        if (releases < 3) {
          throw StateError('release failed');
        }
      }),
      onResume: () async {},
      onRestored: () async {},
    );
    addTearDown(vm.dispose);
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.failed);
    expect(repository.events, ['prepared', 'cleanup']);
    expect(vm.resumeFailed, isTrue);
    expect(vm.canClose, isFalse);
    expect(await vm.retryResume(), isTrue);
    expect(releases, 3);
    expect(vm.canClose, isTrue);
  });

  test('preparation cleanup survives failure without a prepared handle', () async {
    final repository = _Repository()..fail = true..failPreparationCleanup = true;
    var releases = 0;
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => _lease(() async { releases++; }),
      onResume: () async {},
      onRestored: () async {},
    );
    addTearDown(vm.dispose);
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.failed);
    expect(releases, 1);
    expect(vm.exportCleanupFailed, isTrue);
    expect(vm.canClose, isFalse);
    repository.failPreparationCleanup = false;
    expect(await vm.retryExportCleanup(), isTrue);
    expect(vm.canClose, isTrue);
  });

  test('export uses fallback after partial quiesce failure', () async {
    final repository = _Repository();
    var recovered = false;
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async { throw StateError('partial pause'); },
      onResume: () async { recovered = true; },
      onRestored: () async {},
    );
    addTearDown(vm.dispose);
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.failed);
    expect(recovered, isTrue);
    expect(repository.events, isEmpty);
  });

  test('committed VM cannot start another operation after successful rebuild', () async {
    final repository = _Repository();
    final vm = BackupViewModel(
      repository: repository,
      quiesce: () async => _lease(() async {}),
      onResume: () async {},
      onRestored: () async {},
    );
    addTearDown(vm.dispose);
    await vm.pickRestore();
    expect(await vm.restore({BackupSection.personas}), isTrue);
    expect(await vm.pickRestore(), isFalse);
    expect(await vm.restore({BackupSection.personas}), isFalse);
    expect(await vm.export({BackupSection.personas}), BackupExportOutcome.failed);
    expect(vm.failure, isNull);
    expect(repository.events, ['restore']);
  });

  test('root retains committed lease across VM disposal and retries only rebuild', () async {
    final repository = _Repository();
    final oldOwner = _Writer();
    final replacement = _Writer();
    final rebuildStarted = Completer<void>();
    final rebuildGate = Completer<void>();
    var rebuilds = 0;
    late BackupLifecycleCoordinator coordinator;
    coordinator = BackupLifecycleCoordinator(reloadApplication: () async {
      rebuilds++;
      if (rebuilds == 1) {
        rebuildStarted.complete();
        await rebuildGate.future;
        throw StateError('reload failed');
      }
      coordinator.register(replacement);
    });
    coordinator.register(oldOwner);
    final vm = BackupViewModel(
      repository: repository,
      quiesce: coordinator.quiesce,
      onResume: coordinator.recoverPause,
      onRestored: coordinator.reloadAfterRestore,
    );
    var notifications = 0;
    vm.addListener(() { notifications++; });
    await vm.pickRestore();
    final restoring = vm.restore({BackupSection.personas});
    await rebuildStarted.future;
    expect(oldOwner.retired, isTrue);
    expect(oldOwner.resumes, 0);
    vm.dispose();
    final disposedNotifications = notifications;
    expect(coordinator.paused, isTrue);
    rebuildGate.complete();
    expect(await restoring, isTrue);
    expect(coordinator.paused, isTrue);
    expect(notifications, disposedNotifications);
    await coordinator.resolveCommittedRestore();
    expect(rebuilds, 2);
    expect(coordinator.paused, isFalse);
    expect(oldOwner.resumes, 0);
    expect(replacement.resumes, 1);
    expect(repository.events, ['restore']);
    expect(notifications, disposedNotifications);
  });

}
