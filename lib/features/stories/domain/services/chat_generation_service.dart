// 为冻结路由生成分配安全身份、隔离单轮注入并统一流生命周期和按身份取消。
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';

import '../models/chat_failure.dart';
import '../models/chat_generation_event.dart';
import '../models/chat_generation_request.dart';
import '../models/chat_generation_signal.dart';
import '../models/chat_message.dart';
import '../models/chat_routing.dart';
import '../repositories/chat_generation_repository.dart';
import 'chat_generation_prompt_planner.dart';
import 'chat_prompt_injection_registry.dart';
import 'chat_route_executor.dart';

/// Trusted host service: never expose [start]'s plan to an untrusted caller.
/// One instance belongs to one session/capability owner and can run many turns.
final class ChatGenerationService {
  ChatGenerationService(this.repository) : injections = ChatPromptInjectionRegistry();

  final ChatGenerationRepository repository;
  final ChatPromptInjectionRegistry injections;
  final Map<String, ChatManagedGeneration> _active = {};
  final Random _random = Random.secure();
  static const maxConcurrent = 16;
  bool _disposed = false;

  /// 外部选项和注入同步校验并冻结，接受后立即消费 once 注入。
  /// [prepareMessages] 存在且请求使用历史时，按候选异步准备可信历史，
  /// 初始 [messages] 不参与校验或发送，候选结果独立接受 1 MiB 内容校验。
  /// 无回调时仍同步校验和冻结 [messages]，外部选项保持较小输入预算。
  /// raw 请求没有历史标记时既不读取 [messages]，也不调用准备回调。
  /// 执行计划仅由可信宿主提供，不接受 DTO 指定的路由。
  ChatManagedGeneration start({
    required String targetTurnId,
    required ModelExecutionPlan plan,
    required List<ChatMessage> messages,
    required bool Function() isCurrent,
    required void Function(List<ChatRouteAttempt>) onAttempts,
    Future<List<ChatMessage>> Function(ModelExecutionCandidate candidate)?
        prepareMessages,
    ChatGenerationRequest? request,
    SamplingParameters sampling = const SamplingParameters(),
  }) {
    if (_disposed) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
    if (_active.length >= maxConcurrent) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    if (!sampling.isValid) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    final options = request ?? ChatGenerationRequest();
    final registered = injections.snapshot(targetTurnId);
    final prompts = options.orderedPrompts;
    final usesHistory = prompts == null || prompts.any((prompt) => prompt.isHistory);
    final candidatePreparation = usesHistory ? prepareMessages : null;
    const planner = ChatGenerationPromptPlanner();
    final prepared = planner.assemble(
      // 延迟历史仅以空内容校验外部选项和注入；此占位消息不会交给执行器。
      messages: candidatePreparation == null
          ? messages
          : const [ChatMessage(role: ChatMessageRole.user, content: '')],
      request: options,
      registered: registered,
      trustedHistory: true,
    );
    // 192 random bits; generation ids are never supplied by scripts or callers.
    String id;
    do {
      id = List.generate(24, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    } while (_active.containsKey(id));
    late final ChatManagedGeneration operation;
    operation = ChatManagedGeneration._(
      id,
      () => ChatRouteExecutor(repository).generate(
        plan: plan,
        messages: candidatePreparation == null ? prepared : const [],
        prepareMessages: candidatePreparation == null
            ? null
            : (candidate) async {
                if (operation.isEnded || !operation._checkCurrent()) {
                  throw const ChatFailure(ChatFailureKind.interrupted);
                }
                final candidateMessages = await candidatePreparation(candidate);
                if (operation.isEnded || !operation._checkCurrent()) {
                  throw const ChatFailure(ChatFailureKind.interrupted);
                }
                return planner.assemble(
                  messages: candidateMessages,
                  request: options,
                  registered: registered,
                  trustedHistory: true,
                );
              },
        sampling: _sampling(sampling, options.customApi?.sampling),
        isCurrent: operation._checkCurrent,
        onAttempts: (attempts) {
          try {
            onAttempts(attempts);
          } catch (_) {
            operation._fail(ChatFailureKind.request);
          }
        },
      ),
      isCurrent,
      () => _active.remove(id),
    );
    _active[id] = operation;
    injections.consume(targetTurnId, registered);
    return operation;
  }

  static SamplingParameters _sampling(
    SamplingParameters base,
    SamplingParameters? custom,
  ) {
    if (custom == null) {
      return base;
    }
    final replacesLimit = custom.maxTokens != null || custom.omitMaxTokens;
    return SamplingParameters(
      temperature: custom.temperature ?? base.temperature,
      topP: custom.topP ?? base.topP,
      frequencyPenalty: custom.frequencyPenalty ?? base.frequencyPenalty,
      presencePenalty: custom.presencePenalty ?? base.presencePenalty,
      maxTokens: replacesLimit ? custom.maxTokens : base.maxTokens,
      omitMaxTokens: replacesLimit ? custom.omitMaxTokens : base.omitMaxTokens,
      topK: custom.topK ?? base.topK,
      minP: custom.minP ?? base.minP,
      repetitionPenalty: custom.repetitionPenalty ?? base.repetitionPenalty,
      stop: custom.stop ?? base.stop,
      seed: custom.seed ?? base.seed,
    );
  }

  /// False for malformed/unknown/completed ids; never affects another request.
  bool cancel(String generationId) {
    if (generationId.length != 48) {
      return false;
    }
    final operation = _active[generationId];
    if (operation == null) {
      return false;
    }
    operation.cancel();
    return true;
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final operation in _active.values.toList()) {
      operation.cancel();
    }
    injections.clear();
  }
}

final class ChatManagedGeneration {
  ChatManagedGeneration._(
    this.id,
    this._create,
    this._isCurrent,
    this._onEnd,
  ) {
    _controller = StreamController<ChatGenerationSignal>(
      sync: true,
      onListen: () => scheduleMicrotask(_start),
      onCancel: cancel,
      onPause: () {
        _paused = true;
        _subscription?.pause();
      },
      onResume: () {
        _paused = false;
        _flush();
        if (!_ended && !_paused) {
          _subscription?.resume();
        }
      },
    );
  }

  final String id;
  final ChatGeneration Function() _create;
  final bool Function() _isCurrent;
  final void Function() _onEnd;
  late final StreamController<ChatGenerationSignal> _controller;
  final Completer<ChatGenerationResult> _result = Completer();
  final List<ChatGenerationSignal> _pending = [];
  final StringBuffer _text = StringBuffer();
  ChatGeneration? _operation;
  StreamSubscription<ChatGenerationEvent>? _subscription;
  int _textBytes = 0;
  int _reasoningBytes = 0;
  bool _hasText = false;
  bool _ended = false;
  bool _paused = false;
  bool _emitting = false;
  bool _closed = false;
  static const maxOutputBytes = 1024 * 1024;

  /// Single subscription; subscribe before awaiting result. Starts transport.
  /// started -> delta* -> (completed|failed|stopped) -> ended -> stream done.
  /// Cancellation before listening produces stopped -> ended, without started.
  Stream<ChatGenerationSignal> get signals => _controller.stream;

  /// Never throws, never returns partial text after cancellation/failure.
  Future<ChatGenerationResult> get result => _result.future;

  bool get isEnded => _ended;

  bool get _current {
    try {
      return _isCurrent();
    } catch (_) {
      return false;
    }
  }

  bool _checkCurrent() {
    if (_ended) {
      // The executor has its own ended guard. Let its synchronous cancel()
      // publish the stopped routing record while the host still owns the turn.
      return _current;
    }
    if (!_current) {
      cancel();
      return false;
    }
    return true;
  }

  void _start() {
    if (_ended) {
      _flush();
      return;
    }
    if (!_current) {
      cancel();
      return;
    }
    _pending.add(_signal(ChatGenerationSignalKind.started));
    _flush();
    if (_ended) {
      return;
    }
    try {
      final operation = _create();
      if (_ended) {
        _safeCancel(operation);
        return;
      }
      _operation = operation;
      final subscription = operation.events.listen(
        _event,
        onError: (Object error) => _fail(
          error is ChatFailure ? error.kind : ChatFailureKind.request,
        ),
        onDone: () => _fail(ChatFailureKind.interrupted),
      );
      if (_ended) {
        _safeDetach(subscription);
      } else {
        _subscription = subscription;
        if (_paused) {
          subscription.pause();
        }
      }
    } on ChatFailure catch (failure) {
      _fail(failure.kind);
    } catch (_) {
      _fail(ChatFailureKind.request);
    }
  }

  void _event(ChatGenerationEvent event) {
    if (_ended) {
      return;
    }
    if (!_current) {
      cancel();
      return;
    }
    final String text;
    final bool reasoning;
    switch (event) {
      case ChatTextDelta(text: final content):
        text = content;
        reasoning = false;
      case ChatReasoningDelta(text: final content):
        text = content;
        reasoning = true;
      case ChatCompleted(:final reason):
        if (!_hasText) {
          _fail(ChatFailureKind.emptyResponse);
          return;
        }
        _finish(
          ChatGenerationResult(
            kind: ChatGenerationResultKind.completed,
            text: _text.toString(),
            reason: reason,
          ),
          _signal(ChatGenerationSignalKind.completed, event: event),
        );
        return;
    }
    final used = reasoning ? _reasoningBytes : _textBytes;
    if (text.length > maxOutputBytes - used) {
      _fail(ChatFailureKind.responseTooLarge);
      return;
    }
    final bytes = utf8.encode(text).length;
    if (bytes > maxOutputBytes - used) {
      _fail(ChatFailureKind.responseTooLarge);
      return;
    }
    if (reasoning) {
      _reasoningBytes += bytes;
    } else {
      _textBytes += bytes;
      _text.write(text);
      _hasText |= text.trim().isNotEmpty;
    }
    _pending.add(_signal(ChatGenerationSignalKind.delta, event: event));
    _flush();
  }

  ChatGenerationSignal _signal(
    ChatGenerationSignalKind kind, {
    ChatGenerationEvent? event,
    ChatFailureKind? failure,
  }) => ChatGenerationSignal(
    generationId: id, kind: kind, event: event, failure: failure,
  );

  void _fail(ChatFailureKind kind) {
    if (_ended) {
      return;
    }
    if (!_current) {
      cancel();
      return;
    }
    _finish(
      ChatGenerationResult(kind: ChatGenerationResultKind.failed, failure: kind),
      _signal(ChatGenerationSignalKind.failed, failure: kind),
    );
  }

  void cancel() {
    if (_ended) {
      return;
    }
    // Discard every undelivered content/failure before synchronously stopping.
    _pending.clear();
    _paused = false;
    _finish(
      const ChatGenerationResult(kind: ChatGenerationResultKind.stopped),
      _signal(ChatGenerationSignalKind.stopped),
    );
  }

  void _finish(ChatGenerationResult result, ChatGenerationSignal terminal) {
    if (_ended) {
      return;
    }
    _ended = true;
    _text.clear();
    _onEnd();
    final operation = _operation;
    final subscription = _subscription;
    _operation = null;
    _subscription = null;
    if (operation != null) {
      _safeCancel(operation);
    }
    if (subscription != null) {
      _safeDetach(subscription);
    }
    _pending.addAll([terminal, _signal(ChatGenerationSignalKind.ended)]);
    _result.complete(result);
    _flush();
  }

  void _flush() {
    if (_emitting || _closed || !_controller.hasListener) {
      return;
    }
    _emitting = true;
    try {
      while (_pending.isNotEmpty && !_paused) {
        _controller.add(_pending.removeAt(0));
      }
    } finally {
      _emitting = false;
    }
    if (_ended && _pending.isEmpty && !_closed) {
      _closed = true;
      unawaited(_controller.close());
    }
  }

  static void _safeCancel(ChatGeneration operation) {
    try {
      operation.cancel();
    } catch (_) {
      // Transport cleanup errors never escape the capability boundary.
    }
  }

  static void _safeDetach(StreamSubscription<ChatGenerationEvent> subscription) {
    try {
      unawaited(subscription.cancel().then<void>((_) {}, onError: (Object _) {}));
    } catch (_) {
      // Cleanup is best effort and cannot delay cancellation.
    }
  }

  @override
  String toString() => 'ChatManagedGeneration(<redacted>)';
}
