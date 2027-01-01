// 定义 Nyx 原生插件的模型生成门面与原始生成取消句柄。
part of 'nyx_plugin_sdk.dart';

final class NyxPluginGeneration {
  NyxPluginGeneration._(this._host, this._access, this._ports, this.request);

  final NyxPluginHostContext _host;
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  final Future<String?> Function(String prompt) request;
  Future<String?> requestSession(
    String prompt, {
    int? maxChatHistory,
  }) async {
    _require();
    if (maxChatHistory != null && maxChatHistory < 0) {
      throw ArgumentError.value(maxChatHistory, 'maxChatHistory', '历史消息上限不能为负数');
    }
    final ports = _ports;
    if (ports is NyxPluginSessionGenerationPorts) {
      return (ports as NyxPluginSessionGenerationPorts).requestSession(
        _access,
        prompt,
        maxChatHistory: maxChatHistory,
      );
    }
    return request(prompt);
  }
  NyxPluginRawGenerationPorts get _raw => _ports is NyxPluginRawGenerationPorts
      ? _ports as NyxPluginRawGenerationPorts
      : throw UnsupportedError('宿主尚未提供 raw generation 能力');
  Future<NyxGenerationResult?> requestRawDetailed(
    NyxRawGenerationRequest request,
  ) async {
    _require();
    final ports = _ports;
    if (ports is! NyxPluginDetailedGenerationPorts) {
      throw UnsupportedError('宿主尚未提供 detailed generation 能力');
    }
    final operation = _RawGenerationOperation(_access, request, stream: false);
    try {
      operation.check();
      final result = await operation.race(
        (ports as NyxPluginDetailedGenerationPorts).requestRawDetailed(
          _access,
          operation.request,
        ),
      );
      operation.check();
      return result;
    } finally {
      operation.dispose();
    }
  }

  static void _requireTextResult(NyxRawGenerationRequest request) {
    if (request.options.tools.isNotEmpty) {
      throw ArgumentError('tools 需要 requestRawDetailed，以保留工具调用结果');
    }
  }

  Future<String?> requestRaw(NyxRawGenerationRequest request) async {
    _require();
    _requireTextResult(request);
    final operation = _RawGenerationOperation(_access, request, stream: false);
    try {
      operation.check();
      final result = await operation.race(
        _raw.requestRaw(_access, operation.request),
      );
      operation.check();
      return result;
    } finally {
      operation.dispose();
    }
  }

  Stream<String> streamRaw(NyxRawGenerationRequest request) {
    _requireTextResult(request);
    late final StreamController<String> controller;
    StreamSubscription<String>? subscription;
    _RawGenerationOperation? operation;
    var stopped = false;

    void stop([Object? error, StackTrace? stack]) {
      if (stopped) return;
      stopped = true;
      operation?.dispose();
      final source = subscription;
      if (source != null) unawaited(source.cancel());
      if (error != null) controller.addError(error, stack);
      unawaited(controller.close());
    }

    controller = StreamController<String>(
      onListen: () {
        try {
          _require();
          final current = _RawGenerationOperation(
            _access,
            request,
            stream: true,
          );
          operation = current;
          current.onStop = stop;
          current.check();
          subscription = _raw
              .streamRaw(_access, current.request)
              .listen(
                (chunk) {
                  if (stopped) return;
                  try {
                    current.check();
                    controller.add(chunk);
                  } catch (error, stack) {
                    stop(error, stack);
                  }
                },
                onError: (Object error, StackTrace stack) => stop(error, stack),
                onDone: stop,
              );
          if (stopped) {
            unawaited(subscription!.cancel());
          } else if (controller.isPaused) {
            subscription!.pause();
          }
        } catch (error, stack) {
          stop(error, stack);
        }
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () {
        stopped = true;
        operation?.dispose(cancel: true);
        return subscription?.cancel();
      },
    );
    return controller.stream;
  }

  void _require() {
    _access._check();
    _requireActiveAccess(_access);
  }
}

/// 把调用方取消和租约撤销链接到宿主令牌，完成后移除监听，避免长会话积累。
final class _RawGenerationOperation {
  _RawGenerationOperation(
    this.access,
    NyxRawGenerationRequest source, {
    required bool stream,
  }) : sourceToken = source.cancellationToken {
    request = NyxRawGenerationRequest(
      systemPrompt: source.systemPrompt,
      messages: source.messages,
      stream: stream,
      cancellationToken: token,
      conversationIdentity: source.conversationIdentity,
      onTextDelta: source.onTextDelta,
      onReasoningDelta: source.onReasoningDelta,
      maxTokens: source.maxTokens,
      jsonSchema: source.options.jsonSchema,
      tools: source.options.tools,
      toolChoice: source.options.toolChoice,
    );
    access._revokeListeners.add(_revoke);
    sourceToken?._listeners.add(_cancel);
    if (!access.isCurrent) {
      _revoke();
    } else if (sourceToken?.isCancelled == true) {
      _cancel();
    }
  }

  final NyxPluginAccess access;
  final NyxPluginCancellationToken? sourceToken;
  final token = NyxPluginCancellationToken();
  late final NyxRawGenerationRequest request;
  final _stopped = Completer<Object>();
  Object? _error;
  void Function(Object error)? onStop;

  void _revoke() => _stop(const PluginStateException(PluginStateIssue.stale));
  void _cancel() => _stop(StateError('生成已取消'));

  void _stop(Object error) {
    if (_error != null) return;
    _error = error;
    token.cancel();
    _stopped.complete(error);
    onStop?.call(error);
  }

  void check() {
    access._check();
    if (sourceToken?.isCancelled == true) _cancel();
    final error = _error;
    if (error != null) throw error;
  }

  Future<T> race<T>(Future<T> pending) {
    final result = Completer<T>();
    unawaited(
      pending.then(
        (value) {
          if (!result.isCompleted) result.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (!result.isCompleted) result.completeError(error, stack);
        },
      ),
    );
    unawaited(
      _stopped.future.then((error) {
        if (!result.isCompleted) result.completeError(error);
      }),
    );
    return result.future;
  }

  void dispose({bool cancel = false}) {
    access._revokeListeners.remove(_revoke);
    sourceToken?._listeners.remove(_cancel);
    onStop = null;
    if (cancel) token.cancel();
  }
}

