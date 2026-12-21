// 将应用级写入者注册表暴露为备份静默、重载与短快照服务。
import 'dart:async';

import 'package:nyx/core/storage/backup_writer_lifecycle.dart';

import '../backup_repository.dart';

typedef BackupLifecycleAction = Future<void> Function();

/// Keeps rollback recovery with the lifecycle owner, not just the backup page.
final class BackupRestoreLease implements BackupWriterLease {
  BackupRestoreLease._(this._lease);

  final BackupWriterLease _lease;
  BackupRecoveryPending? _rollback;
  Future<void>? _recoveryInFlight;
  bool _replacementCommitted = false;
  bool _replacementRetired = false;

  bool get rollbackPending => _rollback != null;
  bool get replacementCommitted =>
      _replacementCommitted ||
      (_rollback?.commitDirectionConfirmed == true && _rollback!.committed);

  void holdForRollback(BackupRecoveryPending rollback) {
    if (_rollback != null && !identical(_rollback, rollback)) {
      throw StateError('Another backup recovery is pending');
    }
    _rollback = rollback;
    _retainCommitDirection(rollback);
  }

  void _retainCommitDirection(BackupRecoveryPending pending) {
    if (pending.commitDirectionConfirmed && pending.committed) {
      _replacementCommitted = true;
    }
  }

  Future<void> retryRollback() {
    final active = _recoveryInFlight;
    if (active != null) return active;
    final pending = _rollback;
    if (pending == null) return Future<void>.value();
    if (!pending.canRetry) {
      return Future<void>.error(StateError('Backup recovery worker stopped'));
    }
    final completion = Completer<void>();
    _recoveryInFlight = completion.future;
    Future<void>.sync(() async {
      await pending.retry();
      if (!pending.commitDirectionConfirmed) {
        throw StateError('Backup commit direction is unknown');
      }
      if (pending.committed) _replacementCommitted = true;
      _rollback = null;
    }).then<void>((_) {
      _recoveryInFlight = null;
      // 存储恢复与所有者退休分开；退休失败不得重试已消费的恢复句柄。
      completion.complete();
    }, onError: (Object error, StackTrace stackTrace) {
      _recoveryInFlight = null;
      completion.completeError(error, stackTrace);
    });
    return completion.future;
  }

  @override
  Future<void> release() async {
    if (rollbackPending) {
      throw StateError('Backup recovery is incomplete');
    }
    if (_replacementCommitted && !_replacementRetired) {
      throw StateError('Committed writers must retire before release');
    }
    await _lease.release();
  }

  @override
  void commitReplacement() {
    final pending = _rollback;
    if (pending != null &&
        (!pending.commitDirectionConfirmed || !pending.committed)) {
      throw StateError('Backup commit direction is not confirmed');
    }
    if (_replacementRetired) return;
    // 调用所有者前固定提交方向，部分退休失败后也不能解冻旧缓存。
    _replacementCommitted = true;
    _lease.commitReplacement();
    _replacementRetired = true;
  }
}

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
  final _producers = <BackupWriterLifecycleOwner>[];
  bool _preparing = false;
  Future<void>? _reloadInFlight;
  BackupRestoreLease? _lease;
  bool _reloaded = false;

  bool get paused => _preparing || registry.paused;

  /// Register each stateful producer before exposing it in the root shell.
  /// ChatViewModel, NyxAppearanceController and BackgroundImageViewModel implement
  /// this port. Direct repository imports, model editors, plugin/runtime hosts,
  /// bookmarks and other producers need their own registered owner or must be
  /// isolated and awaited by the shell before quiesce. Queue drain alone cannot
  /// stop an unregistered producer from starting another write.
  void Function() register(BackupWriterLifecycleOwner owner) {
    if (_preparing) throw StateError('Producers are stopping');
    final unregister = registry.register(owner);
    _producers.add(owner);
    return () {
      _producers.remove(owner);
      unregister();
    };
  }

  /// 账本和回收站最后冻结，让生产者取消后的最终记账仍能先进入旧代队列。
  void Function() registerStorage(BackupWriterLifecycleOwner owner) {
    if (_preparing) throw StateError('Producers are stopping');
    return registry.register(owner);
  }

  Future<BackupWriterLease> quiesce() async {
    if (_preparing || registry.paused) {
      throw StateError('Writer registry is busy');
    }
    _lease = null;
    _preparing = true;
    BackupWriterLease? lease;
    try {
      final producers = List<BackupWriterLifecycleOwner>.of(_producers);
      Object? producerError;
      StackTrace? producerStack;
      for (final owner in producers) {
        try {
          owner.pauseForBackup();
        } catch (error, stack) {
          producerError ??= error;
          producerStack ??= stack;
        }
      }
      try {
        await Future.wait<void>([
          for (final owner in producers) Future<void>.sync(owner.drainForBackup),
        ]);
      } catch (error, stack) {
        producerError ??= error;
        producerStack ??= stack;
      }
      // 所有生产者停止后才封闭仓库，随后排空汇总、后台 flush 和最终账目。
      // 生产者已在本阶段冻结并排空，注册表只冻结其余存储写入者。
      lease = await registry.quiesce(
        prequiesced: Set<BackupWriterLifecycleOwner>.identity()
          ..addAll(producers),
      );
      _reloaded = false;
      if (producerError != null) {
        Error.throwWithStackTrace(producerError, producerStack!);
      }
      await drainStorage?.call();
      final restoreLease = BackupRestoreLease._(lease);
      _lease = restoreLease;
      return restoreLease;
    } catch (_) {
      try {
        await lease?.release();
      } catch (_) {
        // 注册表保留失败租约，交由显式恢复入口重试。
      }
      rethrow;
    } finally {
      _preparing = false;
    }
  }

  /// Called by BackupViewModel.onRestored. Retained here so shell recovery after
  /// VM disposal joins the same rebuild, and release retries never rebuild twice.
  Future<void> reloadAfterRestore() {
    final lease = _lease;
    if (lease?.rollbackPending ?? false) {
      return Future<void>.error(StateError('Backup recovery is incomplete'));
    }
    if (lease?.replacementCommitted ?? false) {
      try {
        lease!.commitReplacement();
      } catch (error, stackTrace) {
        return Future<void>.error(error, stackTrace);
      }
    }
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
    final lease = _lease;
    if (lease?.rollbackPending ?? false) {
      throw StateError('Backup recovery is incomplete');
    }
    if (!registry.paused) return;
    if (!registry.replacementCommitted &&
        !(lease?.replacementCommitted ?? false)) {
      return;
    }
    await reloadAfterRestore();
    await registry.resolveCommittedReplacement();
  }

  /// Retries storage rollback without resuming any producer.
  Future<void> retryRollback() async {
    await _lease?.retryRollback();
  }

  Future<void> recoverPause() async {
    if (_lease?.rollbackPending ?? false) {
      throw StateError('Backup recovery is incomplete');
    }
    // 生产者排空仍由本次 quiesce 持有，恢复会与尚未完成的冻结竞争。
    if (_preparing) {
      throw StateError('Producers are still stopping');
    }
    if (registry.replacementCommitted ||
        (_lease?.replacementCommitted ?? false)) {
      await resolveCommittedRestore();
      return;
    }
    await registry.recoverPause();
  }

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
