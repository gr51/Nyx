// 验证写入者生命周期注册、冻结、排空、失败恢复与世代租约隔离。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/features/backup/presentation/services/backup_lifecycle_coordinator.dart';

final class _Owner implements BackupWriterLifecycleOwner {
  _Owner(this.events);

  final List<String> events;
  bool frozen = false;
  bool retired = false;
  Future<void>? drain;
  bool failResume = false;
  bool failAfterResume = false;
  bool failPause = false;
  bool failRetire = false;
  void Function()? beforeResume;

  @override
  void pauseForBackup() {
    frozen = true;
    events.add('pause');
    if (failPause) {
      throw StateError('pause failed');
    }
  }

  @override
  Future<void> drainForBackup() async {
    events.add('drain-start');
    await drain;
    events.add('drain-end');
  }

  @override
  Future<void> resumeAfterBackup() async {
    beforeResume?.call();
    events.add('resume');
    if (!failAfterResume) {
      frozen = false;
    }
    if (failResume) {
      throw StateError('resume failed');
    }
    if (failAfterResume) {
      throw StateError('resume failed after enabling');
    }
  }

  @override
  void retireAfterRestore() {
    retired = true;
    frozen = true;
    events.add('retire');
    if (failRetire) {
      throw StateError('retire failed');
    }
  }
}

void main() {
  test('pauses before drain and releases idempotently', () async {
    final events = <String>[];
    final owner = _Owner(events);
    final coordinator = BackupLifecycleCoordinator(
      reloadApplication: () async {},
    );
    coordinator.register(owner);
    final lease = await coordinator.quiesce();
    expect(events, ['pause', 'drain-start', 'drain-end']);
    expect(owner.frozen, isTrue);
    await lease.release();
    await lease.release();
    expect(events, ['pause', 'drain-start', 'drain-end', 'resume']);
    expect(coordinator.paused, isFalse);
  });

  test('freeze takes effect before delayed drain resolves', () async {
    final drain = Completer<void>();
    final events = <String>[];
    final owner = _Owner(events)..drain = drain.future;
    final coordinator = BackupLifecycleCoordinator(
      reloadApplication: () async {},
    );
    coordinator.register(owner);
    final acquiring = coordinator.quiesce();
    expect(owner.frozen, isTrue);
    expect(events, ['pause', 'drain-start']);
    await expectLater(coordinator.recoverPause(), throwsStateError);
    expect(owner.frozen, isTrue);
    expect(() => coordinator.register(_Owner([])), throwsStateError);
    drain.complete();
    final lease = await acquiring;
    expect(events.last, 'drain-end');
    await lease.release();
  });

  test('failed drain restores its owners before surfacing the error', () async {
    final events = <String>[];
    final owner = _Owner(events)
      ..drain = Future<void>.error(StateError('drain failed'));
    final coordinator = BackupLifecycleCoordinator(
      reloadApplication: () async {},
    );
    coordinator.register(owner);
    await expectLater(coordinator.quiesce(), throwsStateError);
    expect(owner.frozen, isFalse);
    expect(coordinator.paused, isFalse);
    expect(events.last, 'resume');
  });

  test('synchronous pause failure releases every partially frozen owner', () async {
    final events = <String>[];
    final first = _Owner(events);
    final second = _Owner(events)..failPause = true;
    final coordinator = BackupLifecycleCoordinator(
      reloadApplication: () async {},
    );
    coordinator.register(first);
    coordinator.register(second);
    await expectLater(coordinator.quiesce(), throwsStateError);
    expect(first.frozen, isFalse);
    expect(second.frozen, isFalse);
    expect(coordinator.paused, isFalse);
    expect(events, ['pause', 'pause', 'drain-start', 'drain-start', 'drain-end', 'drain-end', 'resume', 'resume']);
  });

  test('a failed resume remains retryable', () async {
    final events = <String>[];
    final owner = _Owner(events)..failResume = true;
    final coordinator = BackupLifecycleCoordinator(
      reloadApplication: () async {},
    );
    coordinator.register(owner);
    final lease = await coordinator.quiesce();
    await expectLater(lease.release(), throwsStateError);
    expect(coordinator.paused, isTrue);
    owner.failResume = false;
    await coordinator.recoverPause();
    expect(coordinator.paused, isFalse);
    expect(owner.frozen, isFalse);
  });

  test('failed checkpoint cannot permanently block rollback resume retry', () async {
    final owner = _Owner([])
      ..drain = Future<void>.error(StateError('checkpoint failed'))
      ..failResume = true;
    final coordinator = BackupLifecycleCoordinator(reloadApplication: () async {});
    coordinator.register(owner);
    await expectLater(coordinator.quiesce(), throwsStateError);
    expect(coordinator.paused, isTrue);
    owner.failResume = false;
    await coordinator.recoverPause();
    expect(coordinator.paused, isFalse);
    expect(owner.frozen, isFalse);
  });

  test('failed partial resume refreezes every owner before returning', () async {
    final events = <String>[];
    final first = _Owner(events);
    final second = _Owner(events)..failAfterResume = true;
    final coordinator = BackupLifecycleCoordinator(
      reloadApplication: () async {},
    );
    coordinator.register(first);
    coordinator.register(second);
    final lease = await coordinator.quiesce();
    await expectLater(lease.release(), throwsStateError);
    expect(first.frozen, isTrue);
    expect(second.frozen, isTrue);
    second.failAfterResume = false;
    await lease.release();
    expect(first.frozen, isFalse);
    expect(second.frozen, isFalse);
  });

  test('old lease cannot release a later quiesce generation', () async {
    final events = <String>[];
    final owner = _Owner(events);
    final coordinator = BackupLifecycleCoordinator(
      reloadApplication: () async {},
    );
    coordinator.register(owner);
    final first = await coordinator.quiesce();
    await first.release();
    final second = await coordinator.quiesce();
    await first.release();
    expect(coordinator.paused, isTrue);
    expect(owner.frozen, isTrue);
    await second.release();
    expect(coordinator.paused, isFalse);
  });

  test('released lease called again during next generation does not resume it', () async {
    final events = <String>[];
    final owner = _Owner(events);
    final coordinator = BackupLifecycleCoordinator(
      reloadApplication: () async {},
    );
    coordinator.register(owner);
    final first = await coordinator.quiesce();
    await first.release();
    final second = await coordinator.quiesce();
    final resumeCount = events.where((event) => event == 'resume').length;
    await first.release();
    expect(events.where((event) => event == 'resume').length, resumeCount);
    expect(owner.frozen, isTrue);
    await second.release();
  });

  test('replacement retires old owners and pauses registrations until release', () async {
    final events = <String>[];
    final oldOwner = _Owner(events);
    final replacement = _Owner(events);
    final coordinator = BackupLifecycleCoordinator(
      reloadApplication: () async {},
    );
    coordinator.register(oldOwner);
    final lease = await coordinator.quiesce();
    lease.commitReplacement();
    expect(oldOwner.retired, isTrue);
    coordinator.register(replacement);
    expect(replacement.frozen, isTrue);
    await lease.release();
    expect(replacement.frozen, isFalse);
    expect(oldOwner.frozen, isTrue);
  });

  test('snapshot releases before external work; errors still release', () async {
    final events = <String>[];
    final owner = _Owner(events);
    final coordinator = BackupLifecycleCoordinator(
      reloadApplication: () async {},
    );
    coordinator.register(owner);
    final value = await coordinator.createSnapshot(() async {
      events.add('snapshot');
      return 42;
    });
    events.add('external-save');
    expect(value, 42);
    expect(events, [
      'pause', 'drain-start', 'drain-end', 'snapshot', 'resume', 'external-save',
    ]);
    await expectLater(
      coordinator.createSnapshot<int>(
        () async => throw StateError('snapshot failed'),
      ),
      throwsStateError,
    );
    expect(events.last, 'resume');
  });
  test('unregister during freeze retains owner for committed retirement', () async {
    final owner = _Owner([]);
    final registry = BackupWriterLifecycleRegistry();
    final unregister = registry.register(owner);
    final lease = await registry.quiesce();
    unregister();
    lease.commitReplacement();
    expect(owner.retired, isTrue);
    await lease.release();
    expect(owner.frozen, isTrue);
    expect(() => registry.register(owner), throwsStateError);
  });

  test('partial retirement is irreversible and retries without resuming old owners', () async {
    final first = _Owner([])..failRetire = true;
    final second = _Owner([]);
    final registry = BackupWriterLifecycleRegistry();
    registry.register(first);
    registry.register(second);
    final lease = await registry.quiesce();
    expect(lease.commitReplacement, throwsStateError);
    expect(second.retired, isTrue);
    await expectLater(registry.recoverPause(), throwsStateError);
    await expectLater(lease.release(), throwsStateError);
    first.failRetire = false;
    lease.commitReplacement();
    await lease.release();
    expect(first.frozen, isTrue);
    expect(second.frozen, isTrue);
    expect(first.events, isNot(contains('resume')));
  });

  test('synchronous reentrant release shares attempt and retries after failure', () async {
    final owner = _Owner([]);
    final registry = BackupWriterLifecycleRegistry();
    registry.register(owner);
    final lease = await registry.quiesce();
    Future<void>? reentrant;
    owner.beforeResume = () {
      reentrant = lease.release();
      throw StateError('synchronous resume failure');
    };
    final releasing = lease.release();
    await expectLater(releasing, throwsStateError);
    expect(identical(reentrant, releasing), isTrue);
    expect(registry.paused, isTrue);
    owner.beforeResume = null;
    await lease.release();
    expect(registry.paused, isFalse);
  });

  test('registry rejects registration throughout delayed release', () async {
    final owner = _Owner([]);
    final registry = BackupWriterLifecycleRegistry();
    registry.register(owner);
    final lease = await registry.quiesce();
    lease.commitReplacement();
    final gate = Completer<void>();
    final replacement = _Owner([])..drain = gate.future;
    registry.register(replacement);
    // release invokes drain synchronously before its first await.
    final releasing = lease.release();
    expect(() => registry.register(_Owner([])), throwsStateError);
    gate.complete();
    await releasing;
  });

  test('failed rebuild unregisters its replacement without skipping pending writes', () async {
    final registry = BackupWriterLifecycleRegistry();
    final oldOwner = _Owner([]);
    registry.register(oldOwner);
    final lease = await registry.quiesce();
    lease.commitReplacement();
    final pending = Completer<void>();
    final abandoned = _Owner([])..drain = pending.future;
    final unregister = registry.register(abandoned);
    unregister();
    unregister();
    final replacement = _Owner([]);
    registry.register(replacement);
    var released = false;
    final releasing = lease.release().then((_) { released = true; });
    expect(released, isFalse);
    expect(abandoned.retired, isFalse);
    pending.completeError(StateError('discarded replacement load failed'));
    await releasing;
    expect(abandoned.retired, isTrue);
    expect(abandoned.events, isNot(contains('resume')));
    expect(replacement.frozen, isFalse);
    expect(oldOwner.events, isNot(contains('resume')));
    expect(() => registry.register(abandoned), throwsStateError);
  });

  test('replacement registration pause failure stays owned until safe retirement', () async {
    final registry = BackupWriterLifecycleRegistry();
    final lease = await registry.quiesce();
    lease.commitReplacement();
    final broken = _Owner([])..failPause = true;
    expect(() => registry.register(broken), throwsStateError);
    expect(registry.paused, isTrue);
    await lease.release();
    expect(broken.retired, isTrue);
    expect(broken.events, isNot(contains('resume')));
  });

  test('rebuild retry waits for abandoned writes before loading new caches', () async {
    final gate = Completer<void>();
    final abandoned = _Owner([])..drain = gate.future;
    final replacement = _Owner([]);
    var reloads = 0;
    late BackupLifecycleCoordinator coordinator;
    coordinator = BackupLifecycleCoordinator(reloadApplication: () async {
      reloads++;
      if (reloads == 1) {
        final unregister = coordinator.register(abandoned);
        unregister();
        throw StateError('partial rebuild failed');
      }
      expect(abandoned.retired, isTrue);
      coordinator.register(replacement);
    });
    final lease = await coordinator.quiesce();
    lease.commitReplacement();
    await expectLater(coordinator.reloadAfterRestore(), throwsStateError);
    final retry = coordinator.resolveCommittedRestore();
    expect(reloads, 1);
    expect(abandoned.events.last, 'drain-start');
    expect(coordinator.paused, isTrue);
    gate.completeError(StateError('abandoned write failed'));
    await retry;
    expect(reloads, 2);
    expect(coordinator.paused, isFalse);
    expect(abandoned.events, isNot(contains('resume')));
  });

  test('root recovery joins delayed rebuild and never resumes the retired owner', () async {
    final oldOwner = _Owner([]);
    final replacement = _Owner([]);
    final started = Completer<void>();
    final rebuilt = Completer<void>();
    var reloads = 0;
    late BackupLifecycleCoordinator coordinator;
    coordinator = BackupLifecycleCoordinator(reloadApplication: () async {
      reloads++;
      started.complete();
      await rebuilt.future;
      coordinator.register(replacement);
    });
    coordinator.register(oldOwner);
    final lease = await coordinator.quiesce();
    lease.commitReplacement();
    final reloading = coordinator.reloadAfterRestore();
    await started.future;
    final recovering = coordinator.resolveCommittedRestore();
    expect(reloads, 1);
    expect(oldOwner.retired, isTrue);
    expect(coordinator.paused, isTrue);
    rebuilt.complete();
    await Future.wait([reloading, recovering]);
    await lease.release();
    expect(reloads, 1);
    expect(oldOwner.events, isNot(contains('resume')));
    expect(replacement.events, ['pause', 'drain-start', 'drain-end', 'resume']);
    expect(coordinator.paused, isFalse);
  });

  test('failed root rebuild retries and failed release does not repeat rebuild', () async {
    final oldOwner = _Owner([]);
    final replacement = _Owner([])..failResume = true;
    var reloads = 0;
    late BackupLifecycleCoordinator coordinator;
    coordinator = BackupLifecycleCoordinator(reloadApplication: () async {
      reloads++;
      if (reloads <= 2) {
        throw StateError('reload failed');
      }
      coordinator.register(replacement);
    });
    coordinator.register(oldOwner);
    final lease = await coordinator.quiesce();
    lease.commitReplacement();
    await expectLater(coordinator.resolveCommittedRestore(), throwsStateError);
    await expectLater(coordinator.resolveCommittedRestore(), throwsStateError);
    expect(reloads, 2);
    expect(coordinator.paused, isTrue);
    await expectLater(coordinator.resolveCommittedRestore(), throwsStateError);
    expect(reloads, 3);
    expect(replacement.frozen, isTrue);
    replacement.failResume = false;
    await coordinator.resolveCommittedRestore();
    expect(reloads, 3);
    expect(coordinator.paused, isFalse);
    expect(oldOwner.events, isNot(contains('resume')));
  });
}
