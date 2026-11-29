// 将应用级写入者注册表暴露为备份静默、重载与短快照服务。
import 'dart:async';

import 'package:nyx/core/storage/backup_writer_lifecycle.dart';

typedef BackupLifecycleAction = Future<void> Function();

final class BackupLifecycleCoordinator {
  BackupLifecycleCoordinator({
    required this.reloadApplication,
    BackupWriterLifecycleRegistry? registry,
    this.drainStorage,
  }) : registry = registry ?? BackupWriterLifecycleRegistry();

  final BackupWriterLifecycleRegistry registry;
  /// Await onboarding completion, replacement cache loads and owner registration.
  /// On a failed attempt, unregister and dispose its partial replacement owners
  /// before throwing. The registry retains them until their accepted I/O settles
  /// and retires them; a retry must not expose or reuse that discarded subtree.
  final BackupLifecycleAction reloadApplication;
  final BackupLifecycleAction? drainStorage;
  Future<void>? _reloadInFlight;
  bool _reloaded = false;

  bool get paused => registry.paused;

  /// Register each stateful producer before exposing it in the root shell.
  /// ChatViewModel, NyxAppearanceController and BackgroundImageViewModel implement
  /// this port. Direct repository imports, model editors, plugin/runtime hosts,
  /// bookmarks and other producers need their own registered owner or must be
  /// isolated and awaited by the shell before quiesce. Queue drain alone cannot
  /// stop an unregistered producer from starting another write.
  void Function() register(BackupWriterLifecycleOwner owner) =>
      registry.register(owner);

  Future<BackupWriterLease> quiesce() async {
    final lease = await registry.quiesce();
    _reloaded = false;
    try {
      await drainStorage?.call();
      return lease;
    } catch (_) {
      try {
        await lease.release();
      } catch (_) {
        // The registry retains the lease so the shell can retry recovery.
      }
      rethrow;
    }
  }

  /// Called by BackupViewModel.onRestored. Retained here so shell recovery after
  /// VM disposal joins the same rebuild, and release retries never rebuild twice.
  Future<void> reloadAfterRestore() {
    if (!registry.replacementCommitted) {
      return Future<void>.error(StateError('No committed restore to reload'));
    }
    if (_reloaded) {
      return Future<void>.value();
    }
    final pending = _reloadInFlight;
    if (pending != null) {
      return pending;
    }
    final completion = Completer<void>();
    _reloadInFlight = completion.future;
    Future<void>.sync(() async {
      registry.finishCommittedRetirement();
      await registry.settleAbandonedReplacements();
      await reloadApplication();
    }).then<void>((_) {
      _reloaded = true;
      _reloadInFlight = null;
      completion.complete();
    }, onError: (Object _, StackTrace _) {
      _reloadInFlight = null;
      completion.completeError(StateError('Application reload failed'));
    });
    return completion.future;
  }

  /// Shell recovery after the backup ViewModel is disposed during rebuild.
  Future<void> resolveCommittedRestore() async {
    if (!registry.replacementCommitted) {
      return;
    }
    await reloadAfterRestore();
    await registry.resolveCommittedReplacement();
  }

  Future<void> recoverPause() => registry.recoverPause();

  /// Runs only snapshot creation under the lease; callers save externally afterward.
  Future<T> createSnapshot<T>(Future<T> Function() snapshot) async {
    final lease = await quiesce();
    Object? operationError;
    StackTrace? operationStack;
    late T result;
    try {
      result = await snapshot();
    } catch (error, stackTrace) {
      operationError = error;
      operationStack = stackTrace;
    }
    await lease.release();
    if (operationError != null) {
      Error.throwWithStackTrace(operationError, operationStack!);
    }
    return result;
  }
}
