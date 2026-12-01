// 按内容授权和会话租约编排角色卡后台脚本，限定启动顺序并回收过期运行器。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/features/library/domain/services/character_script_inventory.dart';

/// Mint only after explicit review/approval in the trusted UI. These grants are
/// inert, in-memory values; imported metadata must never supply them.
final class ChatCardBackgroundApproval {
  ChatCardBackgroundApproval.forReviewedScript(CharacterScript script)
    : identity = script.identity,
      contentDigest = digestOf(script.content);

  final CharacterScriptIdentity identity;
  final String contentDigest;

  static String digestOf(String content) =>
      sha256.convert(utf8.encode(content)).toString();

  bool _allows(CharacterScript script) =>
      identity == script.identity && contentDigest == digestOf(script.content);
}

enum ChatCardBackgroundOutcome {
  running,
  disabled,
  emptySelection,
  invalidInventory,
  invalidSelection,
  approvalRequired,
  limitExceeded,
  dependencyUnavailable,
  stale,
  superseded,
  stopped,
  disposed,
  deadlineExceeded,
  runnerFailed,
  cleanupFailed,
  cleanupTimedOut,
}

final class ChatCardBackgroundResult {
  ChatCardBackgroundResult._(
    this.outcome,
    Iterable<CharacterScriptIdentity> ids,
  ) : runningScripts = List.unmodifiable(ids);

  final ChatCardBackgroundOutcome outcome;

  /// Historical result at completion. Consult the controller/lease before use.
  final List<CharacterScriptIdentity> runningScripts;
}

/// The native adapter must check this lease at every side-effect boundary.
/// Route/session/frame replacement must also call stop/activate immediately.
final class ChatCardBackgroundLease {
  ChatCardBackgroundLease._(this._check);

  final bool Function() _check;
  final _cancelled = Completer<void>();

  bool get isCurrent => !_cancelled.isCompleted && _check();
  Future<void> get cancelled => _cancelled.future;

  void _revoke() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}

/// Only approved inline content is executable. source/code/dependencies remain
/// inert inventory metadata; this service never resolves or fetches them.
final class ChatCardBackgroundRequest {
  ChatCardBackgroundRequest._(
    this.script,
    this.sessionId,
    this.frameId,
    this.lease,
  ) : contentDigest = ChatCardBackgroundApproval.digestOf(script.content);

  final CharacterScript script;
  final String sessionId;
  final String frameId;
  final String contentDigest;
  final ChatCardBackgroundLease lease;

  String get content => script.content;
  CharacterScriptIdentity get identity => script.identity;
}

/// A fresh, exclusively owned handle per create call. Creation must not execute
/// card code; failed creation must release its own provisional native resources.
/// start resolves only after child-ready, and must honor cancellation even if
/// readiness arrives after revoke/dispose. revoke synchronously stops effects;
/// dispose releases resources and may run while start is still pending.
abstract interface class ChatCardBackgroundRunner {
  Future<void> start();
  void revoke();
  Future<void> dispose();
}

typedef ChatCardBackgroundRunnerFactory =
    Future<ChatCardBackgroundRunner> Function(
      ChatCardBackgroundRequest request,
    );

/// Attach existing event-document handles and return their synchronous revoker.
/// The callback is trusted and must release partial attachments if it throws.
/// No event hub or native host is created by this service.
typedef ChatCardBackgroundEventAttachment = void Function() Function(
  ChatCardBackgroundRequest request,
  ChatCardBackgroundRunner runner,
);

/// One explicit activation group, with no default capability or native runner.
/// Selection follows inventory order, including folder effective-enabled flags.
/// All selected enabled scripts must be approved and have trusted dependencies
/// available before any child is created. Replacement revokes immediately and
/// waits for old children to be disposed before creating new ones.
final class ChatCardBackgroundScripts {
  ChatCardBackgroundScripts({
    required this._createRunner,
    this._attachEvents,
    this.cleanupTimeout = const Duration(seconds: 5),
  }) {
    _checkDuration(cleanupTimeout, maxStartupTimeout);
  }

  static const maxScripts = 8;
  static const maxStartupTimeout = Duration(seconds: 30);
  static const maxLifetime = Duration(minutes: 30);

  final ChatCardBackgroundRunnerFactory _createRunner;
  final ChatCardBackgroundEventAttachment? _attachEvents;
  final Duration cleanupTimeout;
  final _slots = <_RunnerSlot>{};
  _ActivationGroup? _group;
  bool _disposed = false;
  bool _cleanupFailed = false;

  List<CharacterScriptIdentity> get runningScripts {
    final group = _group;
    if (group == null || !group.lease.isCurrent) return const [];
    return List.unmodifiable(group.ready);
  }

  /// Guards must be synchronous, side-effect-free trusted host predicates.
  /// Pass null inventory after an extraction failure to revoke prior children.
  /// Results describe admission/startup; await stop/dispose for cleanup status.
  Future<ChatCardBackgroundResult> activate({
    required String sessionId,
    required String frameId,
    required CharacterScriptInventory? inventory,
    required Set<CharacterScriptIdentity> selectedScripts,
    required List<ChatCardBackgroundApproval> approvals,
    required bool Function() isCurrent,
    required bool Function(CharacterScript script) dependenciesAvailable,
    bool enabled = false,
    Duration startupTimeout = const Duration(seconds: 5),
    Duration lifetime = const Duration(minutes: 5),
  }) {
    // Invalid/replaced input must also revoke the previous valid activation.
    _group?.cancel(ChatCardBackgroundOutcome.superseded);
    _group = null;
    Future<ChatCardBackgroundResult> reject(
      ChatCardBackgroundOutcome outcome,
    ) => Future.value(ChatCardBackgroundResult._(outcome, const []));
    if (_disposed) return reject(ChatCardBackgroundOutcome.disposed);
    if (!enabled) return reject(ChatCardBackgroundOutcome.disabled);
    if (inventory == null) {
      return reject(ChatCardBackgroundOutcome.invalidInventory);
    }
    if (sessionId.isEmpty || frameId.isEmpty) {
      return reject(ChatCardBackgroundOutcome.invalidSelection);
    }
    _checkDuration(startupTimeout, maxStartupTimeout);
    _checkDuration(lifetime, maxLifetime);
    if (selectedScripts.length > CharacterScriptInventory.maxEntries ||
        approvals.length > CharacterScriptInventory.maxEntries) {
      return reject(ChatCardBackgroundOutcome.limitExceeded);
    }
    final selected = Set<CharacterScriptIdentity>.of(selectedScripts);
    final known = inventory.scripts.map((script) => script.identity).toSet();
    if (!known.containsAll(selected)) {
      return reject(ChatCardBackgroundOutcome.invalidSelection);
    }
    final scripts = [
      for (final script in inventory.scripts)
        if (selected.contains(script.identity) && script.effectivelyEnabled)
          script,
    ];
    if (scripts.isEmpty) {
      return reject(ChatCardBackgroundOutcome.emptySelection);
    }
    if (scripts.length > maxScripts) {
      return reject(ChatCardBackgroundOutcome.limitExceeded);
    }
    if (scripts.any(
      (script) => !approvals.any((grant) => grant._allows(script)),
    )) {
      return reject(ChatCardBackgroundOutcome.approvalRequired);
    }
    final group = _ActivationGroup(
      this,
      scripts,
      isCurrent,
      dependenciesAvailable,
      startupTimeout,
      lifetime,
    );
    _group = group;
    group.startupTimer = Timer(
      startupTimeout,
      () => group.cancel(ChatCardBackgroundOutcome.deadlineExceeded),
    );
    group.lifetimeTimer = Timer(
      lifetime,
      () => group.cancel(ChatCardBackgroundOutcome.deadlineExceeded),
    );
    unawaited(_start(group, sessionId, frameId));
    return group.result.future;
  }

  Future<void> _start(
    _ActivationGroup group,
    String sessionId,
    String frameId,
  ) async {
    try {
      // This includes cancelled factories that have not returned their handle.
      await _whileCurrent(group, _drain());
      if (!group.lease.isCurrent) return;
      for (final script in group.scripts) {
        if (!group.lease.isCurrent) return;
        final request = ChatCardBackgroundRequest._(
          script,
          sessionId,
          frameId,
          group.lease,
        );
        final slot = _RunnerSlot(this, request);
        _slots.add(slot);
        group.slots.add(slot);
        final runner = await _whileCurrent(group, slot.create());
        if (!group.lease.isCurrent) return;
        final attachEvents = _attachEvents;
        if (attachEvents != null) slot.attach(attachEvents(request, runner));
        if (!group.lease.isCurrent) return;
        await _whileCurrent(group, Future<void>.sync(runner.start));
        if (!group.lease.isCurrent) return;
        group.ready.add(script.identity);
      }
      if (!group.lease.isCurrent) return;
      group.started = true;
      group.startupTimer?.cancel();
      group.result.complete(
        ChatCardBackgroundResult._(
          ChatCardBackgroundOutcome.running,
          group.ready,
        ),
      );
    } on _GroupCancelled {
      // The cancellation path already revoked and completed this activation.
    } on _CleanupFailure catch (error) {
      group.cancel(error.outcome);
    } on Object {
      group.cancel(ChatCardBackgroundOutcome.runnerFailed);
    }
  }

  /// Revokes synchronously. The future succeeds only after all owned children
  /// have disposed; a pending factory/disposer times out with a typed failure.
  /// Late factories are still observed and their returned handle disposed once.
  Future<ChatCardBackgroundOutcome> stop() {
    _group?.cancel(ChatCardBackgroundOutcome.stopped);
    _group = null;
    return _stopResult(ChatCardBackgroundOutcome.stopped);
  }

  Future<ChatCardBackgroundOutcome> dispose() {
    _disposed = true;
    _group?.cancel(ChatCardBackgroundOutcome.disposed);
    _group = null;
    return _stopResult(ChatCardBackgroundOutcome.disposed);
  }

  Future<ChatCardBackgroundOutcome> _stopResult(
    ChatCardBackgroundOutcome success,
  ) async {
    try {
      await _drain();
      return success;
    } on _CleanupFailure catch (error) {
      return error.outcome;
    }
  }

  Future<void> _drain() async {
    final pending = [for (final slot in _slots) slot.done.future];
    try {
      await Future.wait(pending).timeout(cleanupTimeout);
    } on TimeoutException {
      throw const _CleanupFailure(ChatCardBackgroundOutcome.cleanupTimedOut);
    }
    if (_cleanupFailed) {
      throw const _CleanupFailure(ChatCardBackgroundOutcome.cleanupFailed);
    }
  }
}

final class _ActivationGroup {
  _ActivationGroup(
    this.owner,
    this.scripts,
    this.isCurrent,
    this.dependenciesAvailable,
    this.startupTimeout,
    this.lifetime,
  ) {
    lease = ChatCardBackgroundLease._(_check);
  }

  final ChatCardBackgroundScripts owner;
  final List<CharacterScript> scripts;
  final bool Function() isCurrent;
  final bool Function(CharacterScript) dependenciesAvailable;
  final Duration startupTimeout;
  final Duration lifetime;
  final clock = Stopwatch()..start();
  late final ChatCardBackgroundLease lease;
  final result = Completer<ChatCardBackgroundResult>();
  final slots = <_RunnerSlot>[];
  final ready = <CharacterScriptIdentity>[];
  ChatCardBackgroundOutcome? reason;
  Timer? startupTimer;
  Timer? lifetimeTimer;
  bool started = false;

  bool _check() {
    if (reason != null) return false;
    if (clock.elapsed >= lifetime ||
        (!started && clock.elapsed >= startupTimeout)) {
      cancel(ChatCardBackgroundOutcome.deadlineExceeded);
      return false;
    }
    try {
      if (owner._disposed || !identical(owner._group, this) || !isCurrent()) {
        cancel(ChatCardBackgroundOutcome.stale);
        return false;
      }
    } on Object {
      cancel(ChatCardBackgroundOutcome.stale);
      return false;
    }
    try {
      if (scripts.any((script) => !dependenciesAvailable(script))) {
        cancel(ChatCardBackgroundOutcome.dependencyUnavailable);
        return false;
      }
    } on Object {
      cancel(ChatCardBackgroundOutcome.dependencyUnavailable);
      return false;
    }
    return reason == null;
  }

  void cancel(ChatCardBackgroundOutcome outcome) {
    if (reason != null) return;
    reason = outcome;
    lease._revoke();
    startupTimer?.cancel();
    lifetimeTimer?.cancel();
    ready.clear();
    for (final slot in slots.reversed) {
      slot.cancel();
    }
    if (!result.isCompleted) {
      result.complete(ChatCardBackgroundResult._(outcome, const []));
    }
  }
}

final class _RunnerSlot {
  _RunnerSlot(this.owner, this.request);

  final ChatCardBackgroundScripts owner;
  final ChatCardBackgroundRequest request;
  final done = Completer<void>();
  ChatCardBackgroundRunner? runner;
  void Function()? detachEvents;
  bool cancelled = false;
  bool disposing = false;

  Future<ChatCardBackgroundRunner> create() async {
    try {
      final created = await owner._createRunner(request);
      runner = created;
      if (cancelled || !request.lease.isCurrent) cancel();
      return created;
    } on Object {
      _finish();
      rethrow;
    }
  }

  void attach(void Function() detach) {
    detachEvents = detach;
    if (cancelled) _detach();
  }

  void _detach() {
    final detach = detachEvents;
    detachEvents = null;
    try {
      detach?.call();
    } on Object {
      owner._cleanupFailed = true;
    }
  }

  void cancel() {
    cancelled = true;
    _detach();
    final created = runner;
    if (created == null || disposing) return;
    disposing = true;
    try {
      created.revoke();
    } on Object {
      owner._cleanupFailed = true;
    }
    unawaited(_dispose(created));
  }

  Future<void> _dispose(ChatCardBackgroundRunner created) async {
    try {
      await created.dispose();
    } on Object {
      owner._cleanupFailed = true;
    } finally {
      _finish();
    }
  }

  void _finish() {
    owner._slots.remove(this);
    if (!done.isCompleted) done.complete();
  }
}

Future<T> _whileCurrent<T>(_ActivationGroup group, Future<T> work) =>
    Future.any([
      work,
      group.lease.cancelled.then<T>((_) => throw const _GroupCancelled()),
    ]);

final class _GroupCancelled implements Exception {
  const _GroupCancelled();
}

final class _CleanupFailure implements Exception {
  const _CleanupFailure(this.outcome);
  final ChatCardBackgroundOutcome outcome;
}

void _checkDuration(Duration value, Duration maximum) {
  if (value <= Duration.zero || value > maximum) {
    throw ArgumentError('Duration is outside the supported bounds.');
  }
}
