// 使用独立 HTTP 客户端执行可取消、有界的流式或完整 JSON 生成，并在输出前分离开头思考块。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_validation.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_event.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_reasoning_splitter.dart';
import '../services/chat_completion_json_parser.dart';
import '../services/chat_completion_sse_parser.dart';
import '../services/native_chat_protocol_codec.dart';
import '../services/native_chat_response_parser.dart';

/// One owned HTTP client per generation, with no retries, discovery or fallback.
final class HttpChatGenerationRepository
    implements ChatGenerationRepository, ChatGenerationDefaults, ChatGenerationByteLimit {
  const HttpChatGenerationRepository({
    this._clientFactory,
    this.headerTimeout = const Duration(seconds: 90),
    this.startTimeout = const Duration(minutes: 5),
    this.idleTimeout = const Duration(seconds: 90),
    this.totalTimeout = const Duration(minutes: 20),
    this.maxTokens = 1024,
    int maxRequestBytes = hardMaxRequestBytes,
    this.maxResponseBytes = 4 * 1024 * 1024,
    this.maxEventBytes = 64 * 1024,
    this.maxContentBytes = 512 * 1024,
    this.maxReasoningBytes = 1024 * 1024,
  }) : // The request ceiling is a hard bound, even with assertions disabled.
       maxRequestBytes = maxRequestBytes > hardMaxRequestBytes
           ? hardMaxRequestBytes
           : maxRequestBytes,
       assert(maxTokens > 0),
       assert(maxRequestBytes > 0),
       assert(maxResponseBytes > 0),
       assert(maxEventBytes > 0),
       assert(maxContentBytes > 0),
       assert(maxReasoningBytes > 0);

  /// Room for a long preset and the conversation it frames.
  static const hardMaxRequestBytes = 1024 * 1024;

  final http.Client Function()? _clientFactory;
  final Duration headerTimeout;
  final Duration startTimeout;
  final Duration idleTimeout;
  final Duration totalTimeout;

  /// The reply length asked for when the request names none.
  @override
  final int maxTokens;
  @override
  final int maxRequestBytes;
  final int maxResponseBytes;
  final int maxEventBytes;
  final int maxContentBytes;
  final int maxReasoningBytes;

  @override
  ChatGeneration generate({
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  }) => _HttpChatGeneration(this, connection, messages, sampling);
}

final class _HttpChatGeneration implements ChatGeneration {
  _HttpChatGeneration(
    this._settings,
    this._connection,
    List<ChatMessage> messages,
    this._sampling,
  )
    // Even empty messages need more than 29 JSON bytes each. Check before
    // copying a caller's potentially huge list; strings themselves stay shared.
    : _messages = messages.length > _settings.maxRequestBytes ~/ 29
          ? null
          : List<ChatMessage>.unmodifiable(messages) {
    _controller = StreamController<ChatGenerationEvent>(
      sync: true,
      onListen: () => scheduleMicrotask(_start),
      onCancel: cancel,
      onPause: () {
        _paused = true;
        _pauseBody();
      },
      onResume: () {
        _paused = false;
        _pump();
        if (!_stopped && !_paused && _bodyPaused) {
          _bodyPaused = false;
          _body?.resume();
        }
        _closeOutput();
      },
    );
  }

  final HttpChatGenerationRepository _settings;
  final ModelConnection _connection;
  final List<ChatMessage>? _messages;
  final SamplingParameters _sampling;
  final _abort = Completer<void>();
  late final _splitter = ChatReasoningSplitter(
    maxInputCodeUnits: _settings.maxContentBytes,
  );
  late final StreamController<ChatGenerationEvent> _controller;
  http.Client? _client;
  StreamSubscription<List<int>>? _body;
  ChatCompletionSseParser? _parser;
  NativeChatResponseParser? _nativeParser;
  BytesBuilder? _jsonBody;
  int _jsonResponseBytes = 0;
  Iterator<ChatGenerationEvent>? _pending;
  Iterator<ChatGenerationEvent>? _tail;
  ChatFailure? _failure;
  Timer? _headersTimer;
  Timer? _idleTimer;
  Timer? _totalTimer;
  bool _stopped = false;
  bool _cancelled = false;
  bool _paused = false;
  bool _bodyPaused = false;
  bool _emitting = false;
  bool _outputClosed = false;
  bool _responseAccepted = false;
  bool _generationStarted = false;

  @override
  Stream<ChatGenerationEvent> get events => _controller.stream;

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _failure = null;
    _stop();
    _closeOutput();
  }

  Future<void> _start() async {
    if (_stopped) return;
    try {
      final ModelConnection connection;
      try {
        connection = ModelConnectionValidation.normalize(_connection);
      } catch (_) {
        throw const ChatFailure(ChatFailureKind.invalidConnection);
      }
      final messages = _messages;
      if (messages == null) {
        throw const ChatFailure(ChatFailureKind.requestTooLarge);
      }
      final bytes = _encodeRequest(connection, messages);
      final request =
          http.AbortableRequest(
              'POST',
              NativeChatProtocolCodec.endpoint(connection, stream: true),
              abortTrigger: _abort.future,
            )
            ..followRedirects = false
            ..maxRedirects = 0
            ..headers['Accept'] = 'text/event-stream'
            ..headers['Content-Type'] = 'application/json; charset=utf-8'
            ..bodyBytes = bytes;
      request.headers.addAll(NativeChatProtocolCodec.headers(connection));
      final client = _settings._clientFactory?.call() ?? http.Client();
      // A supplied factory may synchronously cancel this generation.
      if (_stopped) {
        try {
          client.close();
        } catch (_) {
          // Cleanup failures never cross the transport boundary.
        }
        return;
      }
      _client = client;
      _headersTimer = Timer(_settings.headerTimeout, _timeout);
      _totalTimer = Timer(_settings.totalTimeout, _timeout);
      final response = await client.send(request);
      _headersTimer?.cancel();
      if (_stopped) {
        _discard(response);
        return;
      }
      _responseAccepted = response.statusCode == 200;
      final failure = switch (response.statusCode) {
        200 => null,
        401 || 403 => ChatFailureKind.authentication,
        404 => ChatFailureKind.endpointNotFound,
        429 => ChatFailureKind.rateLimited,
        >= 300 && < 400 => ChatFailureKind.redirect,
        _ => ChatFailureKind.request,
      };
      final contentType = _mediaType(response.headers['content-type']);
      final isJson = contentType == 'application/json';
      final isSse = contentType == null || contentType == 'text/event-stream';
      if (failure != null ||
          (response.contentLength ?? 0) > _settings.maxResponseBytes ||
          !isJson && !isSse) {
        // 仅记录脱敏后的状态码与域名，便于定位上游限流或代理异常。
        // ignore: avoid_print
        print(
          'NyxHttpGen fail: host=${request.url.host} status=${response.statusCode} '
          'kind=${(failure ?? ChatFailureKind.invalidResponse).name} '
          'retryAfter=${response.headers['retry-after'] ?? '-'}',
        );
        _discard(response);
        throw ChatFailure(
          failure ??
              ((response.contentLength ?? 0) > _settings.maxResponseBytes
                  ? ChatFailureKind.responseTooLarge
                  : ChatFailureKind.invalidResponse),
          phase: _responseAccepted
              ? ChatFailurePhase.responseAccepted
              : ChatFailurePhase.responseRejected,
          statusCode: response.statusCode >= 100 && response.statusCode <= 599
              ? response.statusCode
              : null,
        );
      }
      _resetIdle();
      if (isJson) {
        _jsonBody = BytesBuilder(copy: false);
        _jsonResponseBytes = 0;
        _listenBody(
          response.stream,
          onChunk: _addJsonChunk,
          onDone: _finishJsonBody,
        );
      } else {
        if (connection.protocol == ModelProtocol.openAiChat) {
          _parser = ChatCompletionSseParser(
            maxResponseBytes: _settings.maxResponseBytes,
            maxEventBytes: _settings.maxEventBytes,
            maxContentBytes: _settings.maxContentBytes,
            maxReasoningBytes: _settings.maxReasoningBytes,
          );
          _listenBody(
            response.stream,
            onChunk: (chunk) {
              _pending = _separate(_parser!.add(chunk)).iterator;
              _pump();
            },
            onDone: () {
              _pending = _separate(_parser!.close()).iterator;
              _pump();
            },
          );
        } else {
          _nativeParser = NativeChatResponseParser(
            connection.protocol,
            maxResponseBytes: _settings.maxResponseBytes,
            maxEventBytes: _settings.maxEventBytes,
            maxContentBytes: _settings.maxContentBytes,
            maxReasoningBytes: _settings.maxReasoningBytes,
          );
          _listenBody(
            response.stream,
            onChunk: (chunk) {
              _pending = _separate(_nativeParser!.add(chunk)).iterator;
              _pump();
            },
            onDone: () {
              _pending = _separate(_nativeParser!.close()).iterator;
              _pump();
            },
          );
        }
      }
    } on ChatFailure catch (failure) {
      _fail(failure);
    } catch (_) {
      // URLs, headers, JSON and underlying exceptions never cross the boundary.
      _fail(const ChatFailure(ChatFailureKind.request));
    }
  }

  Uint8List _encodeRequest(
    ModelConnection connection,
    List<ChatMessage> messages,
  ) {
    if (connection.protocol != ModelProtocol.openAiChat) {
      final encoded = NativeChatProtocolCodec.encode(
        connection: connection,
        messages: messages,
        sampling: _sampling,
        maxTokens: _settings.maxTokens,
      );
      if (encoded.length > _settings.maxRequestBytes) {
        throw const ChatFailure(ChatFailureKind.requestTooLarge);
      }
      return Uint8List.fromList(encoded);
    }
    final sink = _BoundedBytes(_settings.maxRequestBytes);
    void json(Object? value) {
      final encoder = JsonUtf8Encoder().startChunkedConversion(sink);
      encoder.add(value);
      encoder.close();
    }

    sink.add(utf8.encode('{"model":'));
    json(connection.modelId);
    sink.add(utf8.encode(',"messages":['));
    for (var i = 0; i < messages.length; i++) {
      if (i > 0) sink.add(const [44]);
      final message = messages[i];
      json({'role': message.role.value, 'content': message.content});
    }
    sink.add(utf8.encode('],"stream":true'));
    if (connection.reasoningEffort != ReasoningEffort.auto) {
      sink.add(utf8.encode(',"reasoning_effort":'));
      json(connection.reasoningEffort.name);
    }
    if (connection.thinkingMode != ThinkingMode.auto) {
      sink.add(utf8.encode(',"thinking":'));
      json({'type': connection.thinkingMode.name});
    }
    // Only what was chosen is sent; everything else is the provider's default.
    for (final MapEntry(:key, :value) in <String, num?>{
      if (!_sampling.omitMaxTokens)
        'max_tokens': _sampling.maxTokens ?? _settings.maxTokens,
      'temperature': _sampling.temperature,
      'top_p': _sampling.topP,
      'frequency_penalty': _sampling.frequencyPenalty,
      'presence_penalty': _sampling.presencePenalty,
    }.entries) {
      if (value == null ||
          !value.isFinite ||
          // 0 是采样关闭的写法，不是合法的核采样概率值。
          key == 'top_p' && value <= 0 ||
          connection.extraBody.containsKey(key)) {
        continue;
      }
      sink.add(utf8.encode(',"$key":'));
      json(value);
    }
    for (final entry in connection.extraBody.entries) {
      sink.add(const [44]);
      json(entry.key);
      sink.add(const [58]);
      json(entry.value);
    }
    sink.add(const [125]);
    return sink.bytes.takeBytes();
  }

  void _addJsonChunk(List<int> chunk) {
    final body = _jsonBody;
    if (body == null) return;
    if (chunk.length > _settings.maxResponseBytes - _jsonResponseBytes) {
      _fail(const ChatFailure(ChatFailureKind.responseTooLarge));
      return;
    }
    _jsonResponseBytes += chunk.length;
    body.add(chunk);
  }

  void _finishJsonBody() {
    final body = _jsonBody;
    _jsonBody = null;
    _jsonResponseBytes = 0;
    if (body == null || _stopped) return;
    try {
      final responseBytes = body.takeBytes();
      final events = _connection.protocol == ModelProtocol.openAiChat
          ? ChatCompletionJsonParser(
              maxContentBytes: _settings.maxContentBytes,
              maxReasoningBytes: _settings.maxReasoningBytes,
            ).parse(responseBytes)
          : NativeChatJsonParser(
              maxContentBytes: _settings.maxContentBytes,
              maxReasoningBytes: _settings.maxReasoningBytes,
            ).parse(responseBytes, _connection.protocol);
      _pending = _separate(events).iterator;
      _pump();
    } on ChatFailure catch (failure) {
      _fail(failure);
    } catch (_) {
      _fail(const ChatFailure(ChatFailureKind.invalidResponse));
    }
  }

  void _listenBody(
    Stream<List<int>> stream, {
    required void Function(List<int> chunk) onChunk,
    required void Function() onDone,
  }) {
    final subscription = stream.listen(
      (chunk) {
        if (_stopped || chunk.isEmpty) return;
        _resetIdle();
        onChunk(chunk);
      },
      onError: (Object _) =>
          _fail(const ChatFailure(ChatFailureKind.interrupted)),
      onDone: () {
        if (_stopped) return;
        onDone();
      },
    );
    _body = subscription;
    // Also cover a custom client whose stream completes during listen().
    if (_stopped) {
      _body = null;
      _cancelBody(subscription);
    } else if (_paused) {
      _pauseBody();
    }
  }

  String? _mediaType(String? value) =>
      value?.split(';').first.trim().toLowerCase();

  Iterable<ChatGenerationEvent> _separate(
    Iterable<ChatGenerationEvent> events,
  ) sync* {
    for (final event in events) {
      switch (event) {
        case ChatTextDelta(:final text):
          yield* _splitter.add(text);
        case ChatReasoningDelta():
          yield event;
        case ChatCompleted(:final reason):
          yield* _splitter.close();
          // Both parsers count raw content. An inline thought is not a reply,
          // so apply the same empty-result rules after separating it.
          if (!_splitter.hasContent) {
            throw ChatFailure(switch (reason) {
              ChatFinishReason.stop => ChatFailureKind.emptyResponse,
              ChatFinishReason.length => ChatFailureKind.length,
              ChatFinishReason.contentFilter => ChatFailureKind.contentFilter,
            });
          }
          yield event;
      }
    }
  }

  void _pump() {
    if (_emitting) return;
    try {
      while (!_stopped && !_paused && _pending != null) {
        final iterator = _pending!;
        if (!iterator.moveNext()) {
          _pending = null;
          break;
        }
        final event = iterator.current;
        _emitting = true;
        try {
          _addEvent(event);
        } finally {
          _emitting = false;
        }
        if (event is ChatCompleted) _stop();
      }
    } on ChatFailure catch (failure) {
      _fail(failure);
    } catch (_) {
      _fail(const ChatFailure(ChatFailureKind.invalidResponse));
    }
    _closeOutput();
  }

  void _pauseBody() {
    // A listener can pause again while _pump resumes the same network chunk.
    // Match each upstream pause exactly once rather than stacking pause counts.
    if (_body == null || _bodyPaused) return;
    _bodyPaused = true;
    _body!.pause();
  }

  void _resetIdle() {
    _idleTimer?.cancel();
    _idleTimer = Timer(
      _generationStarted ? _settings.idleTimeout : _settings.startTimeout,
      _timeout,
    );
  }

  void _addEvent(ChatGenerationEvent event) {
    if (!_stopped &&
        !_generationStarted &&
        (event is ChatTextDelta || event is ChatReasoningDelta)) {
      _generationStarted = true;
      _resetIdle();
    }
    _controller.add(event);
  }

  void _timeout() => _fail(const ChatFailure(ChatFailureKind.timeout));

  void _fail(ChatFailure failure) {
    if (_stopped) return;
    _failure = _responseAccepted
        ? failure.atPhase(ChatFailurePhase.responseAccepted)
        : failure;
    _stop();
    _closeOutput();
  }

  void _stop() {
    if (_stopped) return;
    _stopped = true;
    _pending = null;
    _parser = null;
    _nativeParser = null;
    _jsonBody = null;
    _jsonResponseBytes = 0;
    _headersTimer?.cancel();
    _idleTimer?.cancel();
    _totalTimer?.cancel();
    if (!_abort.isCompleted) _abort.complete();
    final body = _body;
    _body = null;
    if (body != null) _cancelBody(body);
    final client = _client;
    _client = null;
    try {
      client?.close();
    } catch (_) {
      // A cleanup diagnostic must not leak or prevent stream completion.
    }
  }

  void _closeOutput() {
    if (!_stopped || _outputClosed) return;
    // Synchronous delivery prevents queued content escaping after cancel().
    // Do not buffer a failure while paused: cancel() may still suppress it.
    if (_emitting || (_paused && !_cancelled)) return;
    if (!_cancelled) {
      // Release a pending prefix before failures too (EOF/body error/timeout).
      // Keep the tail resumable, and let cancellation suppress it and the error.
      final tail = _tail ??= _splitter.close().iterator;
      while (!_paused && !_cancelled && tail.moveNext()) {
        _emitting = true;
        try {
          _addEvent(tail.current);
        } finally {
          _emitting = false;
        }
      }
      if (_paused && !_cancelled) {
        return;
      }
    }
    _tail = null;
    final failure = _failure;
    _failure = null;
    _emitting = true;
    try {
      if (!_cancelled && failure != null) _controller.addError(failure);
    } finally {
      _emitting = false;
    }
    _outputClosed = true;
    unawaited(_controller.close());
  }

  void _discard(http.StreamedResponse response) {
    try {
      _cancelBody(response.stream.listen((_) {}, onError: (Object _) {}));
    } catch (_) {
      // No error/status body is read or retained, even after late headers.
    }
  }

  void _cancelBody(StreamSubscription<List<int>> subscription) {
    try {
      unawaited(
        subscription.cancel().then<void>((_) {}, onError: (Object _) {}),
      );
    } catch (_) {
      // Cleanup is best-effort and cannot delay abort/client close/output close.
    }
  }
}

/// The JSON encoder emits small chunks, so a huge or heavily escaped input
/// string is rejected before allocating its full encoded representation.
final class _BoundedBytes implements Sink<List<int>> {
  _BoundedBytes(this.limit);

  final int limit;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (data.length > limit - bytes.length) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    bytes.add(data);
  }

  @override
  void close() {}
}
