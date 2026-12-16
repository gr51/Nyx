// 逐候选准备并发送请求，统一取消与总期限，仅在已确认的响应拒绝后启用备用。
import 'dart:async';

import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';

import '../models/chat_failure.dart';
import '../models/chat_generation_event.dart';
import '../models/chat_message.dart';
import '../models/chat_routing.dart';
import '../repositories/chat_generation_repository.dart';

final class ChatRouteExecutor {
  const ChatRouteExecutor(this.repository);
  final ChatGenerationRepository repository;

  /// [prepareMessages] 可按候选的连接和分词器重建即将发送的消息。
  /// 准备时间计入路由总期限；准备失败不会触发备用。
  ChatGeneration generate({
    required ModelExecutionPlan plan,
    required List<ChatMessage> messages,
    required bool Function() isCurrent,
    required void Function(List<ChatRouteAttempt>) onAttempts,
    Future<List<ChatMessage>> Function(ModelExecutionCandidate candidate)?
        prepareMessages,
    SamplingParameters sampling = const SamplingParameters(),
  }) => _RoutedGeneration(
    repository,
    plan,
    messages,
    sampling,
    isCurrent,
    onAttempts,
    prepareMessages,
  );
}

final class _RoutedGeneration implements ChatGeneration {
  _RoutedGeneration(
    this._repository,
    this._plan,
    List<ChatMessage> messages,
    this._sampling,
    this._isCurrent,
    this._onAttempts,
    this._prepareMessages,
  ) : _messages = List.unmodifiable(messages) {
    _controller = StreamController<ChatGenerationEvent>(
      sync: true,
      onListen: () => scheduleMicrotask(_start),
      onCancel: cancel,
      onPause: () {
        _paused = true;
        _subscription?.pause();
      },
      onResume: () {
        _paused = false;
        final event = _pendingEvent;
        _pendingEvent = null;
        if (!_cancelled && event != null) _emit(event);
        if (!_paused) _subscription?.resume();
        _close();
      },
    );
  }

  final ChatGenerationRepository _repository;
  final ModelExecutionPlan _plan;
  final List<ChatMessage> _messages;
  final SamplingParameters _sampling;
  final bool Function() _isCurrent;
  final void Function(List<ChatRouteAttempt>) _onAttempts;
  final Future<List<ChatMessage>> Function(ModelExecutionCandidate)?
      _prepareMessages;
  final List<ChatRouteAttempt> _attempts = [];
  final Set<ModelReference> _tried = {};
  final Stopwatch _elapsed = Stopwatch();
  late final StreamController<ChatGenerationEvent> _controller;
  StreamSubscription<ChatGenerationEvent>? _subscription;
  ChatGeneration? _operation;
  Timer? _deadline;
  int _position = 0;
  int _identity = 0;
  bool _ended = false;
  bool _cancelled = false;
  bool _emitting = false;
  bool _paused = false;
  ChatGenerationEvent? _pendingEvent;
  bool _closed = false;
  bool _acceptedEvent = false;
  bool _hasText = false;
  ChatFailure? _failure;

  @override
  Stream<ChatGenerationEvent> get events => _controller.stream;

  bool get _active => !_ended && _isCurrent();

  void _start() {
    if (!_active) {
      cancel();
      return;
    }
    _elapsed.start();
    _deadline = Timer(_plan.timeout, _timeout);
    _next();
  }

  void _next() {
    if (!_active) {
      cancel();
      return;
    }
    if (_elapsed.elapsed >= _plan.timeout) {
      _timeout();
      return;
    }
    if (_position >= _plan.candidates.length || _position >= 8) {
      _finishFailure(const ChatFailure(ChatFailureKind.invalidConnection));
      return;
    }
    final candidate = _plan.candidates[_position++];
    if (!_tried.add(candidate.reference)) {
      _finishFailure(const ChatFailure(ChatFailureKind.invalidConnection));
      return;
    }
    final identity = ++_identity;
    _acceptedEvent = false;
    _hasText = false;
    _attempts.add(
      ChatRouteAttempt(
        reference: candidate.reference,
        result: ChatRouteResult.pending,
      ),
    );
    _publish();
    if (!_readyToSend(identity)) return;
    final prepare = _prepareMessages;
    if (prepare == null) {
      _send(identity, candidate, _messages);
    } else {
      unawaited(_prepareAndSend(identity, candidate, prepare));
    }
  }

  bool _readyToSend(int identity) {
    if (_ended || identity != _identity) return false;
    if (!_isCurrent()) {
      cancel();
      return false;
    }
    if (_ended || identity != _identity) return false;
    if (_elapsed.elapsed >= _plan.timeout) {
      _timeout();
      return false;
    }
    return true;
  }

  Future<void> _prepareAndSend(
    int identity,
    ModelExecutionCandidate candidate,
    Future<List<ChatMessage>> Function(ModelExecutionCandidate) prepare,
  ) async {
    final List<ChatMessage> messages;
    try {
      final prepared = await prepare(candidate);
      if (!_readyToSend(identity)) return;
      messages = List.unmodifiable(prepared);
    } catch (error) {
      if (!_readyToSend(identity)) return;
      _finishFailure(
        error is ChatFailure
            ? error.atPhase(ChatFailurePhase.beforeResponse)
            : const ChatFailure(ChatFailureKind.resourceProcessing),
      );
      return;
    }
    if (_readyToSend(identity)) _send(identity, candidate, messages);
  }

  void _send(
    int identity,
    ModelExecutionCandidate candidate,
    List<ChatMessage> messages,
  ) {
    try {
      final operation = _repository.generate(
        connection: candidate.connection,
        messages: messages,
        sampling: _sampling,
      );
      if (!_active || identity != _identity) {
        operation.cancel();
        return;
      }
      _operation = operation;
      final subscription = operation.events.listen(
        (event) => _event(identity, event),
        onError: (Object error) => _error(identity, error),
        onDone: () =>
            _error(identity, const ChatFailure(ChatFailureKind.interrupted)),
      );
      if (!_active || identity != _identity) {
        unawaited(_cancelSubscription(subscription));
      } else {
        _subscription = subscription;
        if (_paused) subscription.pause();
      }
    } catch (error) {
      _error(identity, error);
    }
  }

  void _event(int identity, ChatGenerationEvent event) {
    if (!_active || identity != _identity) return;
    // Reasoning, text or a finish event is sufficient to prohibit any fallback.
    // HTTP 200 with no event is represented by the transport failure phase.
    _acceptedEvent = true;
    if (event is ChatTextDelta) {
      _hasText |= event.text.trim().isNotEmpty;
    }
    if (event is ChatCompleted) {
      final kind = !_hasText
          ? ChatFailureKind.emptyResponse
          : switch (event.reason) {
              ChatFinishReason.stop => null,
              ChatFinishReason.length => ChatFailureKind.length,
              ChatFinishReason.contentFilter => ChatFailureKind.contentFilter,
            };
      final result = !_hasText
          ? ChatRouteResult.failed
          : event.reason == ChatFinishReason.stop
          ? ChatRouteResult.complete
          : ChatRouteResult.truncated;
      _record(
        result,
        kind == null
            ? null
            : ChatFailure(kind, phase: ChatFailurePhase.responseAccepted),
      );
      if (!_active || identity != _identity) return;
      _ended = true;
      _deadline?.cancel();
      unawaited(_detach());
    }
    if (_paused) {
      _pendingEvent = event;
    } else {
      _emit(event);
    }
    _close();
  }

  void _emit(ChatGenerationEvent event) {
    _emitting = true;
    try {
      _controller.add(event);
    } finally {
      _emitting = false;
    }
  }

  void _error(int identity, Object error) {
    if (!_active || identity != _identity) return;
    var failure = error is ChatFailure
        ? error
        : const ChatFailure(ChatFailureKind.request);
    if (_acceptedEvent) {
      failure = failure.atPhase(ChatFailurePhase.responseAccepted);
    }
    final fallback =
        _plan.strategy == ModelRoutingStrategy.ordered &&
        !_acceptedEvent &&
        failure.permitsOrderedFallback &&
        _position < _plan.candidates.length &&
        _position < 8;
    if (!fallback) {
      _finishFailure(failure);
      return;
    }
    // Invalidate the failed source before observers can stop/switch the chain.
    final nextIdentity = ++_identity;
    final detached = _detach();
    _record(ChatRouteResult.failed, failure);
    unawaited(_advance(nextIdentity, detached));
  }

  Future<void> _advance(int identity, Future<void> detached) async {
    await detached;
    // Yield an event turn so a queued stop between candidates wins.
    await Future<void>.delayed(Duration.zero);
    if (!_active || identity != _identity) return;
    _next();
  }

  void _timeout() => _finishFailure(
    ChatFailure(
      ChatFailureKind.timeout,
      phase: _acceptedEvent
          ? ChatFailurePhase.responseAccepted
          : ChatFailurePhase.beforeResponse,
    ),
  );

  void _finishFailure(ChatFailure failure) {
    if (!_active) return;
    _ended = true;
    _failure = failure;
    _deadline?.cancel();
    ++_identity;
    unawaited(_detach());
    _record(ChatRouteResult.failed, failure);
    _close();
  }

  void _record(ChatRouteResult result, ChatFailure? failure) {
    if (_attempts.isEmpty || _attempts.last.result != ChatRouteResult.pending) {
      return;
    }
    _attempts[_attempts.length - 1] = ChatRouteAttempt(
      reference: _attempts.last.reference,
      result: result,
      failure: failure,
    );
    _publish();
  }

  void _publish() {
    if (_isCurrent()) _onAttempts(List.unmodifiable(_attempts));
  }

  Future<void> _detach() {
    final operation = _operation;
    final subscription = _subscription;
    _operation = null;
    _subscription = null;
    try {
      operation?.cancel();
    } catch (_) {
      // Cleanup diagnostics are never published or persisted.
    }
    return subscription == null
        ? Future<void>.value()
        : _cancelSubscription(subscription);
  }

  Future<void> _cancelSubscription(
    StreamSubscription<ChatGenerationEvent> value,
  ) async {
    try {
      await value.cancel();
    } catch (_) {
      // A failed cleanup does not expose transport errors.
    }
  }

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _ended = true;
    _failure = null;
    _pendingEvent = null;
    ++_identity;
    _deadline?.cancel();
    unawaited(_detach());
    _record(ChatRouteResult.stopped, null);
    _close();
  }

  void _close() {
    if (!_ended || _closed || _emitting || (_paused && !_cancelled)) return;
    _closed = true;
    final failure = _failure;
    _failure = null;
    if (!_cancelled && failure != null) {
      _emitting = true;
      try {
        _controller.addError(failure);
      } finally {
        _emitting = false;
      }
    }
    unawaited(_controller.close());
  }
}
