// 定义应用级写入者冻结、排空、替换退役与恢复的生命周期契约。
import 'dart:async';

abstract interface class BackupWriterLifecycleOwner {
  /// Synchronously rejects mutations and invalidates late producer continuations.
  void pauseForBackup();

  /// Waits for all accepted operations, even after disposal or a failed write.
  /// Only then may a failed final checkpoint throw. Never fail fast while
  /// another accepted operation can still write.
  Future<void> drainForBackup();

  /// Resumes this same owner after a snapshot or a rolled-back restore.
  Future<void> resumeAfterBackup();

  /// Permanently disables writes, including best-effort disposal saves.
  void retireAfterRestore();
}

abstract interface class BackupWriterLease {
  /// Idempotent per lease, including after another transaction has started.
  /// A failed release retains the lease and can be retried.
  Future<void> release();

  /// Call immediately after publication, before rebuilding any application state.
  /// Old owners are never resumed after this call, even if retirement throws.
  void commitReplacement();
}

/// The root shell owns this registry beyond the lifetime of routes and subtrees.
/// Unregistering a frozen owner does not remove it from the active transaction.
final class BackupWriterLifecycleRegistry {
  final List<BackupWriterLifecycleOwner> _owners = [];
  final Expando<bool> _retiredOwners = Expando<bool>('retired writers');
  List<BackupWriterLifecycleOwner> _frozenOwners = [];
  final Set<BackupWriterLifecycleOwner> _pendingRetirement = Set.identity();
  final Set<BackupWriterLifecycleOwner> _abandonedReplacements = Set.identity();
  bool _acquiring = false;
  bool _releasing = false;
  bool _settlingReplacements = false;
  bool _replacementCommitted = false;
  bool _redrainBeforeRelease = false;
  int _generation = 0;
  _RegistryLease? _activeLease;

  bool get paused => _activeLease != null;
  bool get replacementCommitted => _replacementCommitted;

  /// Register before exposing an owner to interaction. During committed rebuild,
  /// new owners are paused immediately and drained before release. Registration
  /// during acquisition, snapshot or release is rejected synchronously.
  /// Unregister a failed rebuild's new owners before disposing them: they are
  /// still drained, then permanently retired instead of resumed on a retry.
  void Function() register(BackupWriterLifecycleOwner owner) {
    if (_acquiring || _releasing || _settlingReplacements ||
        (paused && !_replacementCommitted)) {
      throw StateError('Writer registry is frozen');
    }
    if (_owners.contains(owner) || _frozenOwners.contains(owner) ||
        _retiredOwners[owner] == true) {
      throw StateError('Writer cannot be registered');
    }
    _owners.add(owner);
    if (paused) {
      _frozenOwners.add(owner);
      try {
        owner.pauseForBackup();
      } catch (_) {
        _owners.remove(owner);
        _abandonedReplacements.add(owner);
        throw StateError('Replacement writer pause failed');
      }
    }
    var registered = true;
    return () {
      if (!registered) {
        return;
      }
      registered = false;
      _owners.remove(owner);
      if (_replacementCommitted && _frozenOwners.contains(owner)) {
        _abandonedReplacements.add(owner);
      }
      // Keep the transaction's strong reference until drain/retirement/release.
    };
  }

  /// [prequiesced] owners were already frozen and drained by the caller before
  /// it closed the registry. They stay in this transaction for retirement and
  /// release, but must not be paused or drained a second time.
  Future<BackupWriterLease> quiesce({
    Set<BackupWriterLifecycleOwner> prequiesced = const {},
  }) async {
    if (paused || _acquiring || _releasing) {
      throw StateError('Writer registry is busy');
    }
    _acquiring = true;
    _frozenOwners = List.of(_owners);
    final pendingPause = [
      for (final owner in _frozenOwners)
        if (!prequiesced.contains(owner)) owner,
    ];
    final lease = _RegistryLease(this, ++_generation);
    _activeLease = lease;
    var pauseFailed = false;
    try {
      for (final owner in pendingPause) {
        try {
          owner.pauseForBackup();
        } catch (_) {
          pauseFailed = true;
        }
      }
      // Wait for every owner even when another owner throws synchronously.
      await _drain(pendingPause);
      if (pauseFailed) {
        throw StateError('Writer pause failed');
      }
      return lease;
    } catch (_) {
      try {
        await lease.release();
      } catch (_) {
        // Registry retains the failed lease for recoverPause, including disposal.
      }
      throw StateError('Writers did not reach a stable boundary');
    } finally {
      _acquiring = false;
    }
  }

  /// Only for an uncommitted operation. Cannot resume stale caches after restore.
  Future<void> recoverPause() async {
    if (_acquiring) {
      // The acquisition still owns pending drains and its failure rollback.
      // A shell recovery must not race those drains by resuming producers.
      throw StateError('Writer acquisition is still pending');
    }
    if (_replacementCommitted) {
      throw StateError('Committed restore requires application rebuild');
    }
    await _activeLease?.release();
  }

  /// The shell must finish retirement before attempting an asynchronous rebuild.
  void finishCommittedRetirement() {
    if (_replacementCommitted) {
      _commitReplacement(_generation);
    }
  }

  /// Before retrying a rebuild, finish writes from discarded replacement owners.
  /// New caches must not load before these accepted writes have settled.
  Future<void> settleAbandonedReplacements() async {
    if (!_replacementCommitted || _releasing || _settlingReplacements) {
      throw StateError('Replacement cleanup is unavailable');
    }
    _settlingReplacements = true;
    try {
      final abandoned = List.of(_abandonedReplacements);
      await Future.wait<void>([
        for (final owner in abandoned) _drainReplacement(owner),
      ]);
      for (final owner in abandoned) {
        owner.retireAfterRestore();
        _retiredOwners[owner] = true;
        _abandonedReplacements.remove(owner);
        _frozenOwners.remove(owner);
      }
    } catch (_) {
      throw StateError('Replacement cleanup failed');
    } finally {
      _settlingReplacements = false;
    }
  }

  /// Call only after the shell's rebuild completed successfully.
  Future<void> resolveCommittedReplacement() async {
    if (_replacementCommitted) {
      await _activeLease?.release();
    }
  }

  void _commitReplacement(int generation) {
    if (!_isCurrent(generation) || _releasing || _settlingReplacements) {
      throw StateError('Writer lease is no longer current');
    }
    if (!_replacementCommitted) {
      // Irreversible before invoking external code: a partial retirement must
      // never let recoverPause resume any of the old owners.
      _replacementCommitted = true;
      _pendingRetirement.addAll(_frozenOwners);
      for (final owner in _frozenOwners) {
        _retiredOwners[owner] = true;
      }
      _owners.removeWhere(_pendingRetirement.contains);
      _frozenOwners = [];
    }
    for (final owner in List.of(_pendingRetirement)) {
      try {
        owner.retireAfterRestore();
        _pendingRetirement.remove(owner);
      } catch (_) {
        // Try all owners and retain only failures for an idempotent retry.
      }
    }
    if (_pendingRetirement.isNotEmpty) {
      throw StateError('Writer retirement failed');
    }
  }

  static Future<void> _drain(List<BackupWriterLifecycleOwner> owners) =>
      Future.wait<void>([
        for (final owner in owners) Future<void>.sync(owner.drainForBackup),
      ]).then<void>((_) {});

  Future<void> _release(int generation) async {
    if (!_isCurrent(generation)) {
      return;
    }
    if (_pendingRetirement.isNotEmpty || _settlingReplacements) {
      throw StateError('Writer retirement is incomplete');
    }
    _releasing = true;
    final owners = List<BackupWriterLifecycleOwner>.of(_frozenOwners);
    try {
      if (_replacementCommitted) {
        await Future.wait<void>([
          for (final owner in owners) _drainReplacement(owner),
        ]);
      } else if (_redrainBeforeRelease) {
        try {
          await _drain(owners);
        } catch (_) {
          // Await every accepted operation, but a failed checkpoint must not
          // prevent rollback owners from resuming to offer their save/reload
          // retry. No snapshot or publication follows this recovery release.
        }
      }
      for (final owner in owners) {
        if (_abandonedReplacements.contains(owner)) {
          owner.retireAfterRestore();
          _retiredOwners[owner] = true;
        } else {
          await owner.resumeAfterBackup();
        }
      }
      _replacementCommitted = false;
      _redrainBeforeRelease = false;
      _frozenOwners = [];
      _abandonedReplacements.clear();
      _activeLease = null;
    } catch (_) {
      _redrainBeforeRelease = true;
      // A partially successful resume may enable producers; freeze all of them
      // synchronously before surfacing the failure, even if one pause throws.
      for (final owner in owners) {
        try {
          owner.pauseForBackup();
        } catch (_) {
          // Retain this owner for the next drain/release attempt.
        }
      }
      throw StateError('Writer release failed');
    } finally {
      _releasing = false;
    }
  }

  Future<void> _drainReplacement(BackupWriterLifecycleOwner owner) async {
    try {
      await owner.drainForBackup();
    } catch (_) {
      // An abandoned partial rebuild must settle its I/O, but it will never
      // resume or flush that failed cache. Active replacements still must load
      // and checkpoint successfully before any producer can be released.
      if (!_abandonedReplacements.contains(owner)) {
        throw StateError('Replacement writer did not drain');
      }
    }
  }

  bool _isCurrent(int generation) => paused && generation == _generation;
}

final class _RegistryLease implements BackupWriterLease {
  _RegistryLease(this.registry, this.generation);

  final BackupWriterLifecycleRegistry registry;
  final int generation;
  Future<void>? _releaseInFlight;
  bool _released = false;

  @override
  void commitReplacement() {
    if (_released || _releaseInFlight != null) {
      throw StateError('Writer lease is already releasing');
    }
    registry._commitReplacement(generation);
  }

  @override
  Future<void> release() {
    if (_released) {
      return Future<void>.value();
    }
    final pending = _releaseInFlight;
    if (pending != null) {
      return pending;
    }
    // Install the gate before calling user code: synchronous throws and
    // reentrant release calls must observe the same attempt, never a stale one.
    final completer = Completer<void>();
    final attempt = completer.future;
    _releaseInFlight = attempt;
    Future<void>.sync(() => registry._release(generation)).then<void>((_) {
      _released = true;
      _releaseInFlight = null;
      completer.complete();
    }, onError: (Object _, StackTrace _) {
      _releaseInFlight = null;
      completer.completeError(StateError('Writer release failed'));
    });
    return attempt;
  }
}
