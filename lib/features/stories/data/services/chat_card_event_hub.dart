// 为角色卡脚本提供按会话和文档租约隔离的有界事件分发。
import 'dart:async';
import 'dart:collection';
import 'dart:convert';

typedef ChatCardEventListener = FutureOr<void> Function(
  ChatCardEventDelivery delivery,
);

/// A delivery counts as successful only if the callback completes while its
/// leases are current. Listener errors are counted without sharing their text.
typedef ChatCardEventReport = ({int delivered, int failed, int skipped});

enum ChatCardEventError {
  unavailable,
  invalidArgument,
  limitExceeded,
  deadlineExceeded,
  reentrantDispatch,
  deliveryFailed,
}

enum ChatCardEventOrder { first, last }

final class ChatCardEventException implements Exception {
  const ChatCardEventException(this.code);

  final ChatCardEventError code;

  @override
  String toString() => 'ChatCardEventException(${code.name})';
}

/// An admitted event can be cancelled independently of its document.
final class ChatCardEventDispatch {
  ChatCardEventDispatch._(this._hub, this._run);

  final ChatCardEventHub _hub;
  final _EventRun _run;

  Future<ChatCardEventReport> get result => _run.result.future;

  void cancel() => _hub._abort(_run, ChatCardEventError.unavailable);
}

/// Create one hub per authorized session activation and revoke it at teardown.
/// Guards are trusted, synchronous host checks that must not mutate the hub.
/// This class neither defines nor produces any built-in events.
final class ChatCardEventHub {
  ChatCardEventHub({required this._isCurrent});

  static const maxDocuments = 16;
  static const maxListeners = 128;
  static const maxListenersPerDocument = 32;
  static const maxQueued = 16;
  static const maxNestedDepth = 4;
  static const maxDispatchesPerRun = 32;
  static const maxPayloadBytes = 16 * 1024;
  static const maxTimeout = Duration(seconds: 30);

  final bool Function() _isCurrent;
  final _documents = <ChatCardEventDocument>{};
  final _listeners = <ChatCardEventSubscription>{};
  final _queue = Queue<_EventRun>();
  final _clock = Stopwatch()..start();
  _EventRun? _running;
  bool _draining = false;
  bool _revoked = false;

  /// Bind this handle to the native document identity in the host adapter.
  /// A reload gets a new handle even if it reuses the same message or frame.
  ChatCardEventDocument attachDocument({required bool Function() isCurrent}) {
    _checkActivation();
    if (!_passes(isCurrent)) _fail(ChatCardEventError.unavailable);
    if (_documents.length >= maxDocuments) {
      _fail(ChatCardEventError.limitExceeded);
    }
    final document = ChatCardEventDocument._(this, isCurrent);
    _documents.add(document);
    return document;
  }

  /// Dispatch trusted host data to the activation, or only to [target].
  /// Pending dispatches run in FIFO order. The listeners and arguments are
  /// snapshotted at admission; a removed listener will still be skipped.
  /// [timeout] includes both time in the queue and listener execution.
  /// [requestCurrent] is checked at admission and delivery boundaries; call
  /// [revoke] or revoke the document to immediately interrupt its callbacks.
  Future<ChatCardEventReport> dispatch(
    String event,
    List<Object?> arguments, {
    ChatCardEventDocument? target,
    Duration timeout = const Duration(seconds: 5),
    bool Function()? requestCurrent,
  }) async {
    if (Zone.current[this] != null) {
      _fail(ChatCardEventError.reentrantDispatch);
    }
    return enqueue(
      event,
      arguments,
      target: target,
      timeout: timeout,
      requestCurrent: requestCurrent,
    ).result;
  }

  /// Admit an event synchronously so a caller can acknowledge admission
  /// separately from completion. A listener may enqueue work, but must not
  /// wait for the queued result from inside its current delivery.
  ChatCardEventDispatch enqueue(
    String event,
    List<Object?> arguments, {
    ChatCardEventDocument? target,
    Duration timeout = const Duration(seconds: 5),
    bool Function()? requestCurrent,
  }) {
    final start = _clock.elapsed;
    _checkActivation();
    if (timeout <= Duration.zero || timeout > maxTimeout) {
      _fail(ChatCardEventError.invalidArgument);
    }
    if (requestCurrent != null && !_passes(requestCurrent)) {
      _fail(ChatCardEventError.unavailable);
    }
    if (_queue.length >= maxQueued) _fail(ChatCardEventError.limitExceeded);
    final eventData = _snapshot(event, arguments, target);
    final deadline = start + timeout;
    final remaining = deadline - _clock.elapsed;
    if (remaining <= Duration.zero) _fail(ChatCardEventError.deadlineExceeded);
    final run = _EventRun(eventData, deadline, requestCurrent);
    run.timer = Timer(
      remaining,
      () => _abort(run, ChatCardEventError.deadlineExceeded),
    );
    _queue.addLast(run);
    if (!_draining) {
      _draining = true;
      scheduleMicrotask(() => unawaited(_drain()));
    }
    return ChatCardEventDispatch._(this, run);
  }

  /// Permanently end this activation. Pending waiters are released immediately.
  void revoke() {
    if (_revoked) return;
    _revoked = true;
    for (final run in [_running, ..._queue]) {
      if (run != null) _abort(run, ChatCardEventError.unavailable);
    }
    for (final document in _documents.toList()) {
      document.revoke();
    }
  }

  void _checkActivation() {
    if (_revoked || !_passes(_isCurrent)) {
      revoke();
      _fail(ChatCardEventError.unavailable);
    }
  }

  void _documentRevoked(ChatCardEventDocument document) {
    _documents.remove(document);
    for (final run in _queue.toList()) {
      if (identical(run.event.target, document)) {
        _abort(run, ChatCardEventError.unavailable);
      }
    }
    final run = _running;
    if (run == null) return;
    if (identical(run.event.target, document)) {
      _abort(run, ChatCardEventError.unavailable);
      return;
    }
    for (final delivery in run.deliveries) {
      if (delivery._dependsOn(document)) delivery._interrupt();
    }
  }

  void _abort(_EventRun run, ChatCardEventError reason) {
    if (run.result.isCompleted) return;
    run.aborted = reason;
    run.timer.cancel();
    _queue.remove(run);
    for (final delivery in run.deliveries) {
      delivery._interrupt();
    }
    run.result.completeError(ChatCardEventException(reason));
  }

  Future<void> _drain() async {
    try {
      while (_queue.isNotEmpty) {
        final run = _running = _queue.removeFirst();
        try {
          final report = await _deliver(run, run.event);
          // The final check also covers the await between delivery and return.
          _check(run, run.event.target);
          run.result.complete(report);
        } catch (error, stack) {
          if (!run.result.isCompleted) run.result.completeError(error, stack);
        } finally {
          run.timer.cancel();
          _running = null;
        }
      }
    } finally {
      _draining = false;
    }
  }

  void _check(
    _EventRun run,
    ChatCardEventDocument? target, [
    ChatCardEventDelivery? parent,
  ]) {
    if (run.aborted case final reason?) _fail(reason);
    _checkActivation();
    if (_clock.elapsed >= run.deadline) {
      _abort(run, ChatCardEventError.deadlineExceeded);
      _fail(ChatCardEventError.deadlineExceeded);
    }
    final requestCurrent = run.requestCurrent;
    if (requestCurrent != null && !_passes(requestCurrent)) {
      _abort(run, ChatCardEventError.unavailable);
      _fail(ChatCardEventError.unavailable);
    }
    if ((target != null && !target._current()) ||
        (parent != null && !parent._lineageCurrent())) {
      _fail(ChatCardEventError.unavailable);
    }
  }

  _EventData _snapshot(
    String event,
    List<Object?> arguments,
    ChatCardEventDocument? target,
  ) {
    _checkName(event);
    if (target != null &&
        (!identical(target._hub, this) || !target._current())) {
      _fail(ChatCardEventError.unavailable);
    }
    return _EventData(event, _JsonSnapshot().copy(arguments), target, [
      for (final entry in _listeners)
        if (entry._event == event &&
            (target == null || identical(entry._document, target)))
          entry,
    ]);
  }

  Future<ChatCardEventReport> _deliver(
    _EventRun run,
    _EventData event, [
    ChatCardEventDelivery? parent,
  ]) async {
    var delivered = 0;
    var failed = 0;
    var skipped = 0;
    for (final entry in event.listeners) {
      _check(run, event.target, parent);
      final document = entry._document;
      final listener = entry._listener;
      if (listener == null || !document._current()) {
        skipped++;
        continue;
      }
      _check(run, event.target, parent);
      // Removing the exact entry before invoking it also protects nested emits.
      if (entry._once) entry.stop();
      final delivery = ChatCardEventDelivery._(run, event, document, parent);
      run.deliveries.add(delivery);
      try {
        final outcome = await delivery._invoke(listener);
        _check(run, event.target, parent);
        if (!document._current() || outcome == _Outcome.skipped) {
          skipped++;
        } else if (outcome == _Outcome.failed) {
          failed++;
        } else {
          delivered++;
        }
      } finally {
        run.deliveries.remove(delivery);
      }
    }
    _check(run, event.target, parent);
    return (delivered: delivered, failed: failed, skipped: skipped);
  }
}

final class ChatCardEventDocument {
  ChatCardEventDocument._(this._hub, this._isCurrent);

  final ChatCardEventHub _hub;
  final bool Function() _isCurrent;
  final _entries = <(String, String), ChatCardEventSubscription>{};
  bool _revoked = false;

  /// [listenerId] represents callback identity within this document and event.
  /// A duplicate returns the original subscription and keeps its mode. Its
  /// position only changes if the caller supplies an explicit [order].
  ChatCardEventSubscription on(
    String event,
    String listenerId,
    ChatCardEventListener listener, {
    ChatCardEventOrder? order,
  }) => _register(event, listenerId, listener, once: false, order: order);

  ChatCardEventSubscription once(
    String event,
    String listenerId,
    ChatCardEventListener listener, {
    ChatCardEventOrder? order,
  }) => _register(event, listenerId, listener, once: true, order: order);

  bool remove(String event, String listenerId) {
    _hub._checkActivation();
    if (!_current()) return false;
    return _entries[(event, listenerId)]?.stop() ?? false;
  }

  bool contains(String event, String listenerId) {
    _hub._checkActivation();
    return _current() && _entries.containsKey((event, listenerId));
  }

  void revoke() {
    if (_revoked) return;
    _revoked = true;
    for (final entry in _entries.values.toList()) {
      entry.stop();
    }
    _hub._documentRevoked(this);
  }

  bool _current() {
    if (_revoked || !_passes(_isCurrent)) {
      revoke();
      return false;
    }
    return true;
  }

  ChatCardEventSubscription _register(
    String event,
    String listenerId,
    ChatCardEventListener listener, {
    required bool once,
    ChatCardEventOrder? order,
  }) {
    _hub._checkActivation();
    if (!_current()) _fail(ChatCardEventError.unavailable);
    _checkName(event);
    _checkName(listenerId);
    final key = (event, listenerId);
    final previous = _entries[key];
    if (previous != null) {
      if (order != null) _place(previous, order);
      return previous;
    }
    if (_entries.length >= ChatCardEventHub.maxListenersPerDocument ||
        _hub._listeners.length >= ChatCardEventHub.maxListeners) {
      _fail(ChatCardEventError.limitExceeded);
    }
    final entry = ChatCardEventSubscription._(this, key, listener, once);
    _entries[key] = entry;
    _place(entry, order);
    return entry;
  }

  void _place(ChatCardEventSubscription entry, ChatCardEventOrder? order) {
    final listeners = _hub._listeners;
    listeners.remove(entry);
    if (order == ChatCardEventOrder.first) {
      final rest = listeners.toList();
      listeners
        ..clear()
        ..add(entry)
        ..addAll(rest);
    } else {
      listeners.add(entry);
    }
  }
}

final class ChatCardEventSubscription {
  ChatCardEventSubscription._(
    this._document,
    this._key,
    this._listener,
    this._once,
  );

  final ChatCardEventDocument _document;
  final (String, String) _key;
  final bool _once;
  ChatCardEventListener? _listener;

  String get _event => _key.$1;

  /// Idempotent. A stale handle cannot stop a replacement registration.
  bool stop() {
    if (_listener == null) return false;
    _listener = null;
    _document._entries.remove(_key);
    _document._hub._listeners.remove(this);
    return true;
  }
}

final class ChatCardEventDelivery {
  ChatCardEventDelivery._(this._run, this._event, this._document, this._parent);

  final _EventRun _run;
  final _EventData _event;
  final ChatCardEventDocument _document;
  final ChatCardEventDelivery? _parent;
  final _completion = _DeliveryCompletion();
  Future<void>? _child;
  bool _interrupted = false;

  String get event => _event.name;
  List<Object?> get arguments => _event.arguments;

  /// Check again before forwarding or accepting a transport acknowledgement.
  bool get isCurrent {
    if (_completion.outcome.isCompleted || _interrupted) return false;
    try {
      _hub._check(_run, _event.target, _parent);
      return _document._current();
    } on ChatCardEventException {
      return false;
    }
  }

  /// Lets a transport drop its pending callback on revocation or completion.
  /// Closing the delivery cannot preempt code already running in a callback.
  Future<void> get whenClosed => _completion.closed.future;

  ChatCardEventHub get _hub => _document._hub;
  int get _depth => _parent == null ? 0 : _parent._depth + 1;

  /// Run a nested event before continuing the current event. A callback can
  /// await it without waiting on the outer FIFO. Only one child per callback
  /// may be pending at a time, and children share the original deadline.
  /// This is a trusted host capability, just like [ChatCardEventHub.dispatch].
  Future<ChatCardEventReport> dispatch(
    String event,
    List<Object?> arguments, {
    ChatCardEventDocument? target,
  }) {
    try {
      _hub._check(_run, _event.target, _parent);
      if (!isCurrent) _fail(ChatCardEventError.unavailable);
      if (_child != null ||
          _depth >= ChatCardEventHub.maxNestedDepth ||
          _run.dispatches >= ChatCardEventHub.maxDispatchesPerRun) {
        _fail(ChatCardEventError.limitExceeded);
      }
      final eventData = _hub._snapshot(event, arguments, target);
      _run.dispatches++;
      final future = Future<ChatCardEventReport>.microtask(() async {
        try {
          return await _hub._deliver(_run, eventData, this);
        } finally {
          _child = null;
        }
      });
      // Join children even if the callback returns before awaiting its emit.
      _child = future.then<void>((_) {}, onError: (Object _, StackTrace _) {});
      return future;
    } on ChatCardEventException catch (error, stack) {
      return Future.error(error, stack);
    }
  }

  bool _dependsOn(ChatCardEventDocument document) =>
      identical(_document, document) ||
      (_parent?._dependsOn(document) ?? false);

  bool _lineageCurrent() =>
      !_interrupted &&
      _document._current() &&
      (_parent?._lineageCurrent() ?? true);

  void _interrupt() {
    _interrupted = true;
    _completion.finish(_Outcome.skipped);
  }

  Future<_Outcome> _invoke(ChatCardEventListener listener) async {
    // Late acknowledgements retain only this latch, rather than the hub or
    // payload. Keep an error handler attached even after interruption.
    final completion = _completion;
    try {
      final result = runZoned<FutureOr<void>>(
        () => listener(this),
        zoneValues: {_hub: this},
      );
      if (result is Future<void>) {
        unawaited(
          result.then<void>(
            (_) => completion.finish(_Outcome.delivered),
            onError: (Object _, StackTrace _) =>
                completion.finish(_Outcome.failed),
          ),
        );
      } else {
        completion.finish(_Outcome.delivered);
      }
    } catch (_) {
      completion.finish(_Outcome.failed);
    }
    final outcome = await completion.outcome.future;
    await _child;
    return _interrupted ? _Outcome.skipped : outcome;
  }
}

enum _Outcome { delivered, failed, skipped }

final class _DeliveryCompletion {
  final outcome = Completer<_Outcome>();
  final closed = Completer<void>();

  void finish(_Outcome result) {
    if (outcome.isCompleted) return;
    closed.complete();
    outcome.complete(result);
  }
}

final class _EventData {
  _EventData(this.name, this.arguments, this.target, this.listeners);

  final String name;
  final List<Object?> arguments;
  final ChatCardEventDocument? target;
  final List<ChatCardEventSubscription> listeners;
}

final class _EventRun {
  _EventRun(this.event, this.deadline, this.requestCurrent);

  final _EventData event;
  final Duration deadline;
  final bool Function()? requestCurrent;
  final result = Completer<ChatCardEventReport>();
  final deliveries = <ChatCardEventDelivery>{};
  late final Timer timer;
  ChatCardEventError? aborted;
  int dispatches = 1;
}

Never _fail(ChatCardEventError code) => throw ChatCardEventException(code);

bool _passes(bool Function() guard) {
  try {
    return guard();
  } catch (_) {
    return false;
  }
}

void _checkName(String value) {
  if (value.isEmpty || value.length > 128) {
    _fail(ChatCardEventError.invalidArgument);
  }
}

final class _JsonSnapshot {
  static const _maxSafeInteger = 9007199254740991;
  final _ancestors = HashSet<Object>.identity();
  var _stringUnits = 0;
  var _nodes = 0;

  List<Object?> copy(List<Object?> arguments) {
    final result = _value(arguments, 0) as List<Object?>;
    if (utf8.encode(jsonEncode(result)).length >
        ChatCardEventHub.maxPayloadBytes) {
      _fail(ChatCardEventError.limitExceeded);
    }
    return result;
  }

  String _string(String value) {
    _stringUnits += value.length;
    if (_stringUnits > ChatCardEventHub.maxPayloadBytes) {
      _fail(ChatCardEventError.limitExceeded);
    }
    return value;
  }

  Object? _value(Object? value, int depth) {
    if (depth > 12 || ++_nodes > 1024) _fail(ChatCardEventError.limitExceeded);
    if (value == null || value is bool) return value;
    if (value is String) return _string(value);
    if (value is int && value >= -_maxSafeInteger && value <= _maxSafeInteger) {
      return value;
    }
    if (value is double && value.isFinite) return value;
    if (value is List<Object?> || value is Map<Object?, Object?>) {
      if (!_ancestors.add(value)) _fail(ChatCardEventError.invalidArgument);
      try {
        if (value is List<Object?>) {
          return List<Object?>.unmodifiable([
            for (final item in value) _value(item, depth + 1),
          ]);
        }
        final result = <String, Object?>{};
        for (final entry in (value as Map<Object?, Object?>).entries) {
          final key = entry.key;
          if (key is! String) _fail(ChatCardEventError.invalidArgument);
          result[_string(key)] = _value(entry.value, depth + 1);
        }
        return Map<String, Object?>.unmodifiable(result);
      } finally {
        _ancestors.remove(value);
      }
    }
    _fail(ChatCardEventError.invalidArgument);
  }
}
