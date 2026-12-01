// 将已认证的角色卡文档请求接入会话事件中心，并限制回执与文档租约。
import 'dart:async';

import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';

import 'chat_card_event_hub.dart';

/// The stable portion of the native request identity. The request number and
/// request nonce change on every call, even within the same document.
typedef ChatCardEventDocumentIdentity = ({
  String sessionId,
  int epoch,
  int generation,
  String frameId,
  String documentUrl,
  int revision,
  String documentLeaseId,
});

ChatCardEventDocumentIdentity chatCardEventDocumentIdentity(
  CompatibilityScriptIdentity request,
) => (
  sessionId: request.sessionId,
  epoch: request.epoch,
  generation: request.generation,
  frameId: request.frameId,
  documentUrl: request.documentUrl,
  revision: request.revision,
  documentLeaseId: request.documentLeaseId,
);

typedef ChatCardEventTransport = FutureOr<void> Function(
  ChatCardEventTransportDelivery delivery,
);

final class ChatCardEventTransportDelivery {
  ChatCardEventTransportDelivery._({
    required this.document,
    required this.eventId,
    required this.event,
    required this.listenerId,
    required this.args,
    required this.isCurrent,
    required this.whenClosed,
  });

  /// The transport uses this identity to address the native frame. Only the
  /// event ID, event name, listener ID and args belong in the script payload.
  final ChatCardEventDocumentIdentity document;
  final String eventId;
  final String event;
  final String listenerId;
  final List<Object?> args;

  /// Check before handing work to the exact document, including after awaits.
  final bool Function() isCurrent;

  /// Closes on ACK, failure, deadline or revocation. Drop the native work and
  /// revoke any outstanding callback-scoped effects when this closes.
  final Future<void> whenClosed;
}

/// One adapter per user-authorized session/surface activation. Its transport is
/// inert until the owner binds an authenticated native document. Never obtain
/// the identity or either currentness guard from a script's `params`.
/// Custom emits are currently document-local; trusted host events may target
/// one document or broadcast. Cross-document custom routing and awaited nested
/// callbacks require a separately authorized transport and callback lineage.
final class ChatCardEventAdapter {
  ChatCardEventAdapter({
    required this.sessionId,
    required this.epoch,
    required this._isCurrent,
    required this._deliver,
    Iterable<String> hostEvents = const [],
    // ignore: prefer_initializing_formals
    bool Function(String event)? customHostEvent,
    Duration ackTimeout = const Duration(seconds: 2),
  }) :
       _hostEvents = Set.unmodifiable(hostEvents.map(_name)),
       _customHostEvent = customHostEvent,
       _ackTimeout = ackTimeout {
    if (ackTimeout <= Duration.zero ||
        ackTimeout > const Duration(seconds: 5)) {
      _fail(ChatCardEventError.invalidArgument);
    }
  }

  static const methods = {
    'event.subscribe',
    'event.unsubscribe',
    'event.emit',
    'event.emitAndWait',
    'event.ack',
  };

  // Reserve the public lifecycle families, including enum-style aliases.
  // Host events outside these families must be declared at construction.
  static final _lifecycle = RegExp(
    r'^(?:(?:tavern|iframe|nyx)_events?(?:_|$)|'
    r'(?:js_)?(?:generation|stream_token)(?:_|$)|'
    r'chat_(?:changed|id_changed|created|deleted|loaded|renamed)(?:_|$)|'
    r'(?:user_|character_)?message_(?:received|sent|rendered|edited|deleted|'
    r'updated|swiped|swipe_added|swipe_deleted|file_embedded|reasoning_edited)'
    r'(?:_|$)|(?:app_ready|more_messages_loaded|impersonate_ready|'
    r'extras_connected)$|(?:settings|extensions|world_?info|'
    r'chat_?completion|text_?completion|(?:oai_)?preset|'
    r'character|group)_(?:changed|loaded|updated|edited|renamed|'
    r'deleted|duplicated|first_load|activated|settings|model|source|'
    r'prompt|member)(?:_|$))',
  );
  static final _camel = RegExp(r'([a-z0-9])([A-Z])');
  static final _separator = RegExp(r'[^a-z0-9]+');
  static final _control = RegExp(r'[\x00-\x1f\x7f]');
  static int _nextEventId = 0;

  final String sessionId;
  final int epoch;
  final bool Function() _isCurrent;
  final ChatCardEventTransport _deliver;
  final Set<String> _hostEvents;

  /// 宿主已持久化、可安全广播的自定义事件（如脚本按钮）。
  /// 名称仍由宿主持有的白名单判定，脚本负载不能扩大这一范围。
  final bool Function(String event)? _customHostEvent;
  final Duration _ackTimeout;
  final _clock = Stopwatch()..start();
  final _documents = <String, _BoundDocument>{};
  final _pending = <String, _PendingAck>{};
  late final _hub = ChatCardEventHub(isCurrent: _activationCurrent);
  bool _disposed = false;

  /// The guard must remain valid beyond the registration request. Revoke the
  /// old identity before binding a rebuilt frame, even if its frame ID matches.
  void attachDocument(
    ChatCardEventDocumentIdentity identity, {
    required bool Function() isCurrent,
  }) {
    _checkActivation();
    if (identity.sessionId != sessionId ||
        identity.epoch != epoch ||
        !_passes(isCurrent)) {
      _fail(ChatCardEventError.unavailable);
    }
    final previous = _documents[identity.frameId];
    if (previous != null) {
      if (previous.identity != identity || !_passes(previous.isCurrent)) {
        _fail(ChatCardEventError.unavailable);
      }
      return;
    }
    if (_documents.length >= ChatCardEventHub.maxDocuments) {
      _fail(ChatCardEventError.limitExceeded);
    }
    final handle = _hub.attachDocument(isCurrent: isCurrent);
    _documents[identity.frameId] = _BoundDocument(identity, handle, isCurrent);
  }

  /// A delayed revoke for an old document cannot remove its replacement.
  void revokeDocument(ChatCardEventDocumentIdentity identity) {
    final document = _documents[identity.frameId];
    if (document == null || document.identity != identity) return;
    _documents.remove(identity.frameId);
    document.handle.revoke();
    for (final pending in _pending.values) {
      if (pending.document == identity) pending.finish(false);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _hub.revoke();
    _documents.clear();
    for (final pending in _pending.values) {
      pending.finish(false);
    }
    _pending.clear();
  }

  /// Only a trusted owner can call this API. Nothing in the adapter produces
  /// lifecycle events or treats a script event as evidence of host activity.
  Future<ChatCardEventReport> dispatchHost(
    String event,
    List<Object?> args, {
    ChatCardEventDocumentIdentity? target,
    bool Function()? requestCurrent,
  }) async {
    _checkActivation();
    _name(event);
    if (!_isHostEvent(event) && !_isCustomHostEvent(event)) {
      _fail(ChatCardEventError.invalidArgument);
    }
    return _hub.dispatch(
      event,
      args,
      target: target == null ? null : _document(target).handle,
      requestCurrent: requestCurrent,
    );
  }

  /// [identity] and [lease] must come from the same authenticated native
  /// request. Subscribe/unsubscribe use callback identity within the document.
  Future<Object?> dispatch(
    String method,
    Map<String, Object?> params, {
    required CompatibilityScriptIdentity identity,
    required CompatibilityScriptLease lease,
  }) async {
    _checkActivation();
    if (!lease.isCurrent()) _fail(ChatCardEventError.unavailable);
    final document = _document(chatCardEventDocumentIdentity(identity));
    switch (method) {
      case 'event.subscribe':
        _keys(params, const {'event', 'listenerId', 'once', 'order'});
        final event = _name(params['event']);
        final id = _name(params['listenerId']);
        final once = params.containsKey('once') ? params['once'] : false;
        if (once is! bool) _fail(ChatCardEventError.invalidArgument);
        final order = switch (params['order']) {
          'first' => ChatCardEventOrder.first,
          'last' => ChatCardEventOrder.last,
          null when !params.containsKey('order') => null,
          _ => _fail(ChatCardEventError.invalidArgument),
        };
        if (!lease.isCurrent()) _fail(ChatCardEventError.unavailable);
        Future<void> listener(ChatCardEventDelivery delivery) =>
            _forward(document.identity, id, delivery);
        final existed = document.handle.contains(event, id);
        final subscription = once
            ? document.handle.once(event, id, listener, order: order)
            : document.handle.on(event, id, listener, order: order);
        if (!existed) {
          unawaited(
            lease.ended.then((reason) {
              if (reason != null) subscription.stop();
            }),
          );
        }
        return true;
      case 'event.unsubscribe':
        _keys(params, const {'event', 'listenerId'});
        final event = _name(params['event']);
        final id = _name(params['listenerId']);
        if (!lease.isCurrent()) _fail(ChatCardEventError.unavailable);
        return document.handle.remove(event, id);
      case 'event.emit':
      case 'event.emitAndWait':
        _keys(params, const {'event', 'args'});
        final event = _name(params['event']);
        final args = params['args'];
        if (args is! List<Object?>) _fail(ChatCardEventError.invalidArgument);
        if (_isHostEvent(event)) _fail(ChatCardEventError.unavailable);
        return _emit(
          document,
          event,
          args,
          lease,
          wait: method != 'event.emit',
        );
      case 'event.ack':
        _keys(params, const {'eventId', 'ok'});
        final eventId = _name(params['eventId']);
        final ok = params['ok'];
        if (ok is! bool) _fail(ChatCardEventError.invalidArgument);
        if (!lease.isCurrent() ||
            !acknowledge(document.identity, eventId: eventId, ok: ok)) {
          _fail(ChatCardEventError.unavailable);
        }
        return true;
      default:
        _fail(ChatCardEventError.unavailable);
    }
  }

  /// For transports that return authenticated native callback receipts
  /// directly, without using another script request slot. Never supply the
  /// document from the script payload; use the actual authenticated sender.
  bool acknowledge(
    ChatCardEventDocumentIdentity document, {
    required String eventId,
    required bool ok,
  }) {
    if (eventId.isEmpty || eventId.length > 128) return false;
    final pending = _pending[eventId];
    if (pending == null ||
        pending.document != document ||
        !pending.isCurrent()) {
      return false;
    }
    pending.finish(ok);
    return true;
  }

  Future<Object?> _emit(
    _BoundDocument document,
    String event,
    List<Object?> args,
    CompatibilityScriptLease lease, {
    required bool wait,
  }) async {
    // The callback and its new script call arrive on different Dart stacks.
    // A synchronous wait from that document would block its own ACK.
    if (wait &&
        _pending.values.any(
          (pending) =>
              pending.document == document.identity &&
              !pending.outcome.isCompleted,
        )) {
      _fail(ChatCardEventError.reentrantDispatch);
    }
    var admitted = false;
    final run = _hub.enqueue(
      event,
      args,
      target: document.handle,
      requestCurrent: () =>
          lease.isCurrent() || (!wait && admitted && lease.revocation == null),
    );
    unawaited(
      lease.ended.then((reason) {
        if (reason != null) run.cancel();
      }),
    );
    if (!wait) {
      // A normal request close hands the queued event to the document lease.
      // A cancellation before that close still cancels the queued work.
      admitted = true;
      unawaited(run.result.then<void>((_) {}, onError: (Object _) {}));
      return const {'queued': true};
    }
    final report = await run.result;
    if (!lease.isCurrent()) _fail(ChatCardEventError.unavailable);
    if (report.failed != 0) {
      _fail(ChatCardEventError.deliveryFailed);
    }
    return {
      'delivered': report.delivered,
      'failed': report.failed,
      'skipped': report.skipped,
    };
  }

  Future<void> _forward(
    ChatCardEventDocumentIdentity document,
    String listenerId,
    ChatCardEventDelivery delivery,
  ) async {
    if (!delivery.isCurrent) _fail(ChatCardEventError.unavailable);
    final id = (++_nextEventId).toString();
    final expiresAt = _clock.elapsed + _ackTimeout;
    final pending = _PendingAck(
      document,
      () => _clock.elapsed < expiresAt && delivery.isCurrent,
    );
    _pending[id] = pending;
    final timer = Timer(_ackTimeout, () => pending.finish(false));
    unawaited(delivery.whenClosed.then((_) => pending.finish(false)));
    try {
      if (!pending.isCurrent()) _fail(ChatCardEventError.unavailable);
      try {
        final sent = _deliver(
          ChatCardEventTransportDelivery._(
            document: document,
            eventId: id,
            event: delivery.event,
            listenerId: listenerId,
            args: delivery.arguments,
            isCurrent: pending.isCurrent,
            whenClosed: pending.closed.future,
          ),
        );
        if (sent is Future<void>) {
          unawaited(
            sent.then<void>(
              (_) {},
              onError: (Object _) {
                pending.finish(false);
              },
            ),
          );
        }
      } catch (_) {
        pending.finish(false);
      }
      if (!await pending.outcome.future) {
        _fail(ChatCardEventError.deliveryFailed);
      }
    } finally {
      timer.cancel();
      pending.finish(false);
      _pending.remove(id);
    }
  }

  /// 只在宿主声明的事件表内判定；脚本的 `event.emit` 仍按生命周期白名单拒绝。
  bool _isCustomHostEvent(String event) {
    if (event.isEmpty || event.trim().isEmpty || event.length > 128) {
      return false;
    }
    try {
      return _customHostEvent?.call(event) ?? false;
    } catch (_) {
      return false;
    }
  }

  bool _isHostEvent(String event) {
    final normalized = event
        .trim()
        .replaceAllMapped(_camel, (match) => '${match[1]}_${match[2]}')
        .toLowerCase()
        .replaceAll(_separator, '_');
    return _hostEvents.contains(event) || _lifecycle.hasMatch(normalized);
  }

  bool _activationCurrent() => !_disposed && _passes(_isCurrent);

  void _checkActivation() {
    if (_activationCurrent()) return;
    dispose();
    _fail(ChatCardEventError.unavailable);
  }

  _BoundDocument _document(ChatCardEventDocumentIdentity identity) {
    final document = _documents[identity.frameId];
    if (document == null || document.identity != identity) {
      _fail(ChatCardEventError.unavailable);
    }
    if (!_passes(document.isCurrent)) {
      revokeDocument(identity);
      _fail(ChatCardEventError.unavailable);
    }
    return document;
  }

  static String _name(Object? value) {
    if (value is! String ||
        value.trim().isEmpty ||
        value.length > 128 ||
        _control.hasMatch(value)) {
      _fail(ChatCardEventError.invalidArgument);
    }
    return value;
  }

  static void _keys(Map<String, Object?> params, Set<String> allowed) {
    if (params.length > allowed.length ||
        params.keys.any((key) => !allowed.contains(key))) {
      _fail(ChatCardEventError.invalidArgument);
    }
  }
}

final class _BoundDocument {
  _BoundDocument(this.identity, this.handle, this.isCurrent);

  final ChatCardEventDocumentIdentity identity;
  final ChatCardEventDocument handle;
  final bool Function() isCurrent;
}

final class _PendingAck {
  _PendingAck(this.document, this._guard);

  final ChatCardEventDocumentIdentity document;
  bool Function()? _guard;
  final outcome = Completer<bool>();
  final closed = Completer<void>();

  bool isCurrent() => _guard?.call() ?? false;

  void finish(bool ok) {
    if (outcome.isCompleted) return;
    _guard = null;
    closed.complete();
    outcome.complete(ok);
  }
}

Never _fail(ChatCardEventError code) => throw ChatCardEventException(code);

bool _passes(bool Function() guard) {
  try {
    return guard();
  } catch (_) {
    return false;
  }
}
