// 覆盖变量控制器的权威重载、失败冻结、并发 flush、会话切换和销毁隔离。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_binding.dart';
import 'package:nyx/features/stories/domain/variables/variable_document_owner.dart';
import 'package:nyx/features/stories/domain/variables/variable_store.dart';
import 'package:nyx/features/stories/presentation/view_models/variable_controller.dart';

void main() {
  final address = VariableAddress.global();

  test('load, lost ack freeze and reload replace optimistic mirror from owner', () async {
    var authoritative = VariableSnapshot(revision: 0, values: const {});
    var failAfter = true;
    final controller = VariableController(openBinding: (lease) async => _Binding(
      lease: lease, snapshot: authoritative,
      onWrite: (expected, operation) async {
        authoritative = VariableSnapshot.fromValues(revision: expected + 1,
            values: {...authoritative.values, operation.address: operation.values});
        if (failAfter) {
          throw const ChatSessionFailure(ChatSessionFailureKind.save);
        }
        return expected + 1;
      },
    ));
    expect(await controller.flush(), isFalse);
    expect(await controller.reload(), isTrue);
    controller.store!.set(address, 'value', 'durable');
    expect(await controller.flush(), isFalse);
    expect(controller.needsReset, isTrue);
    expect(controller.failure, ChatSessionFailureKind.save);
    expect(controller.store!.pendingOperationCount, 1);
    expect(controller.store!.set(address, 'value', 'blocked'), isFalse);
    final old = controller.store;
    expect(await controller.reload(), isTrue);
    expect(identical(old, controller.store), isFalse);
    expect(controller.store!.get(address, 'value'), 'durable');
    expect(controller.store!.revision, 1);
    expect(controller.needsReset, isFalse);
    failAfter = false;
    controller.store!.set(address, 'value', 'next');
    expect(await controller.flush(), isTrue);
    expect(controller.failure, isNull);
    controller.dispose();
  });

  test('flush shares future, reload waits and deactivate revokes in-flight owner', () async {
    final reached = Completer<void>();
    final release = Completer<void>();
    var commits = 0;
    final controller = VariableController(openBinding: (lease) async => _Binding(
      lease: lease, snapshot: VariableSnapshot(revision: 0, values: const {}),
      onWrite: (expected, operation) async {
        reached.complete();
        await release.future;
        if (!lease.isActive) {
          return null;
        }
        commits++;
        return expected + 1;
      },
    ));
    await controller.reload();
    controller.store!.set(address, 'value', 1);
    final flushing = controller.flush();
    expect(identical(flushing, controller.flush()), isTrue);
    await reached.future;
    expect(await controller.reload(), isFalse);
    controller.deactivate();
    expect(controller.store, isNull);
    release.complete();
    expect(await flushing, isFalse);
    expect(commits, 0);
    controller.dispose();
  });

  test('direct store flush also prevents reset while an ack is outstanding', () async {
    final release = Completer<void>();
    final controller = VariableController(openBinding: (lease) async => _Binding(
      lease: lease, snapshot: VariableSnapshot(revision: 0, values: const {}),
      onWrite: (expected, operation) async {
        await release.future;
        return expected + 1;
      },
    ));
    await controller.reload();
    controller.store!.set(address, 'value', 1);
    final flushing = controller.store!.flush();
    expect(await controller.reload(), isFalse);
    release.complete();
    expect(await flushing, isTrue);
    controller.dispose();
  });

  test('late load cannot replace a newer activation, even for the same chat', () async {
    final first = Completer<VariableBinding>();
    late VariableWriteLease oldLease;
    var calls = 0;
    final controller = VariableController(openBinding: (lease) {
      if (calls++ == 0) {
        oldLease = lease;
        return first.future;
      }
      return Future.value(_Binding(lease: lease,
        snapshot: VariableSnapshot(revision: 5, values: {address: {'value': 'new'}}),
        onWrite: (expected, operation) async => expected + 1,
      ));
    });
    final oldLoading = controller.reload();
    controller.deactivate();
    expect(await controller.reload(), isTrue);
    first.complete(_Binding(lease: oldLease,
      snapshot: VariableSnapshot(revision: 1, values: {address: {'value': 'old'}}),
      onWrite: (expected, operation) async => expected + 1,
    ));
    expect(await oldLoading, isFalse);
    expect(oldLease.isActive, isFalse);
    expect(controller.store!.get(address, 'value'), 'new');
    controller.dispose();
  });

  test('load error is classified without retaining raw exceptions', () async {
    final controller = VariableController(openBinding: (lease) async {
      throw StateError('synthetic-secret');
    });
    expect(await controller.reload(), isFalse);
    expect(controller.failure, ChatSessionFailureKind.load);
    expect(controller.store, isNull);
    expect(controller.isLoading, isFalse);
    controller.dispose();
    expect(await controller.reload(), isFalse);
    expect(await controller.flush(), isFalse);
  });

  test('failed reload revokes retained old stores and keeps writes closed', () async {
    var loads = 0;
    var commits = 0;
    final leases = <VariableWriteLease>[];
    final controller = VariableController(openBinding: (lease) async {
      leases.add(lease);
      if (++loads == 2) {
        throw StateError('synthetic load failure');
      }
      return _Binding(lease: lease,
        snapshot: VariableSnapshot(revision: 0, values: const {}),
        onWrite: (expected, operation) async {
          commits++;
          return expected + 1;
        },
      );
    });
    expect(await controller.reload(), isTrue);
    final old = controller.store!;
    old.set(address, 'value', 'old');
    expect(await controller.reload(), isFalse);
    expect(controller.store, isNull);
    expect(leases.every((lease) => !lease.isActive), isTrue);
    expect(await old.flush(), isFalse);
    expect(await controller.flush(), isFalse);
    expect(commits, 0);
    expect(await controller.reload(), isTrue);
    expect(old.reset(VariableSnapshot(revision: 0, values: const {})), isTrue);
    old.set(address, 'value', 'still-old');
    expect(await old.flush(), isFalse);
    controller.store!.set(address, 'value', 'new');
    expect(await controller.flush(), isTrue);
    expect(commits, 1);
    controller.dispose();
  });

  test('old ack cannot complete or clear a new activation flush', () async {
    final oldReached = Completer<void>();
    final oldRelease = Completer<void>();
    final newReached = Completer<void>();
    final newRelease = Completer<void>();
    var loads = 0;
    final controller = VariableController(openBinding: (lease) async {
      final oldActivation = loads++ == 0;
      return _Binding(lease: lease,
        snapshot: VariableSnapshot(revision: 0, values: const {}),
        onWrite: (expected, operation) async {
          (oldActivation ? oldReached : newReached).complete();
          await (oldActivation ? oldRelease : newRelease).future;
          return expected + 1;
        },
      );
    });
    await controller.reload();
    final old = controller.store!;
    old.set(address, 'value', 'old');
    final oldFlush = controller.flush();
    await oldReached.future;
    controller.deactivate();
    expect(await controller.reload(), isTrue);
    final current = controller.store!;
    current.set(address, 'value', 'new');
    final newFlush = controller.flush();
    await newReached.future;
    oldRelease.complete();
    expect(await oldFlush, isFalse);
    expect(old.revision, 0);
    expect(current.revision, 0);
    expect(current.get(address, 'value'), 'new');
    expect(identical(controller.flush(), newFlush), isTrue);
    expect(controller.failure, isNull);
    newRelease.complete();
    expect(await newFlush, isTrue);
    expect(current.revision, 1);
    controller.dispose();
  });

  test('mismatched or revoked load bindings leave all writes closed', () async {
    final foreignLease = VariableWriteLease();
    final controller = VariableController(openBinding: (lease) async => _Binding(
      lease: foreignLease, snapshot: VariableSnapshot(revision: 0, values: const {}),
      onWrite: (expected, operation) async => expected + 1,
    ));
    expect(await controller.reload(), isFalse);
    expect(foreignLease.isActive, isFalse);
    expect(controller.failure, ChatSessionFailureKind.invalidRecord);
    expect(controller.store, isNull);
    expect(await controller.flush(), isFalse);
    controller.dispose();

    final revoked = VariableController(openBinding: (lease) async {
      lease.revoke();
      return _Binding(lease: lease, snapshot: VariableSnapshot(revision: 0, values: const {}),
        onWrite: (expected, operation) async => expected + 1);
    });
    expect(await revoked.reload(), isFalse);
    expect(revoked.store, isNull);
    expect(await revoked.flush(), isFalse);
    revoked.dispose();
  });

  test('dispose during loading revokes lease and prevents late notification', () async {
    final pending = Completer<VariableBinding>();
    late VariableWriteLease lease;
    final controller = VariableController(openBinding: (incoming) {
      lease = incoming;
      return pending.future;
    });
    var notifications = 0;
    controller.addListener(() => notifications++);
    final loading = controller.reload();
    controller.dispose();
    final before = notifications;
    pending.complete(_Binding(lease: lease,
      snapshot: VariableSnapshot(revision: 0, values: const {}),
      onWrite: (expected, operation) async => expected + 1,
    ));
    expect(await loading, isFalse);
    expect(lease.isActive, isFalse);
    expect(controller.store, isNull);
    expect(notifications, before);
  });
}

final class _Binding implements VariableBinding {
  const _Binding({required this.lease, required this.snapshot, required this.onWrite});
  @override
  final VariableWriteLease lease;
  @override
  final VariableSnapshot snapshot;
  final Future<int?> Function(int expected, VariableWriteOperation operation) onWrite;
  @override
  Future<int?> write({required int expectedRevision, required VariableWriteOperation operation}) async {
    if (!lease.isActive || operation.expectedRevision != expectedRevision) {
      return null;
    }
    final acknowledged = await onWrite(expectedRevision, operation);
    return lease.isActive ? acknowledged : null;
  }
}
