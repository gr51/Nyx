// 使用独立 HTTP 客户端执行可取消、有界的流式或完整 JSON 生成，按连接配置的请求超时限时，并在输出前分离开头思考块。
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:nyx/core/network/streaming_http_transport.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_validation.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/plugins/domain/models/nyx_generation_options.dart';
import 'package:nyx/features/plugins/domain/services/plugin_generation_quota.dart';
import '../../domain/repositories/plugin_model_generation_repository.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_event.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_reasoning_splitter.dart';
import '../../domain/services/chat_usage_purpose.dart';
import '../../domain/services/model_context_window.dart';
import '../services/chat_completion_json_parser.dart';
import '../../domain/repositories/chat_image_repository.dart';
import 'local_chat_image_repository.dart';
import '../services/chat_completion_sse_parser.dart';
import '../services/chat_response_usage.dart';
import '../services/native_chat_protocol_codec.dart';
import '../services/native_chat_response_parser.dart';

/// One owned transport per generation, with no retries, discovery or fallback.
final class HttpChatGenerationRepository
    implements
        ChatGenerationRepository,
        ChatGenerationDefaults,
        ChatGenerationByteLimit,
        PluginModelGenerationPort,
        PluginDetailedModelGenerationPort {
  /// Provide either [clientFactory] for the default package:http adapter or
  /// [transportFactory] to create a fresh transport for each generation.
  const HttpChatGenerationRepository({
    HttpClientFactory? clientFactory,
    StreamingHttpTransport Function()? transportFactory,
    this.usageStatsRepository,
    this.images = const LocalChatImageRepository(),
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
  }) : _clientFactory = clientFactory,
       _transportFactory = transportFactory,
       // The request ceiling is a hard bound, even with assertions disabled.
       maxRequestBytes = maxRequestBytes > hardMaxRequestBytes
           ? hardMaxRequestBytes
           : maxRequestBytes,
       assert(maxTokens > 0),
       assert(maxRequestBytes > 0),
       assert(maxResponseBytes > 0),
       assert(maxEventBytes > 0),
       assert(maxContentBytes > 0),
       assert(maxReasoningBytes > 0),
       assert(clientFactory == null || transportFactory == null);

  /// Room for a long preset and the conversation it frames.
  static const hardMaxRequestBytes = 1024 * 1024;

  final HttpClientFactory? _clientFactory;
  final StreamingHttpTransport Function()? _transportFactory;
  final UsageStatsRepository? usageStatsRepository;
  final ChatImageRepository images;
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
  }) => _maybeWrapRetry(
    connection,
    () => _HttpChatGeneration(this, connection, messages, sampling),
  );

  @override
  ChatGeneration generateForPlugin({
    required PluginModelGenerationScope scope,
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  }) => _maybeWrapRetry(
    connection,
    () => _HttpChatGeneration(
      this,
      connection,
      messages,
      sampling,
      pluginScope: scope,
    ),
  );

  @override
  ChatGeneration generateDetailedForPlugin({
    required PluginModelGenerationScope scope,
    required ModelConnection connection,
    required List<ChatMessage> messages,
    required NyxGenerationOptions options,
    SamplingParameters sampling = const SamplingParameters(),
  }) => _maybeWrapRetry(
    connection,
    () => _HttpChatGeneration(
      this,
      connection,
      messages,
      sampling,
      pluginScope: scope,
      options: options,
    ),
  );

  ChatGeneration _maybeWrapRetry(
    ModelConnection connection,
    ChatGeneration Function() create,
  ) {
    if (connection.maxRetries <= 0) return create();
    return _RetryingChatGeneration(
      maxRetries: connection.maxRetries,
      create: create,
    );
  }
}

/// 在尚未输出任何正文前，对瞬时错误（超时、网络中断、429、5xx）按指数退避自动重试。
final class _RetryingChatGeneration implements ChatGeneration {
  _RetryingChatGeneration({required this.maxRetries, required this.create}) {
    _controller = StreamController<ChatGenerationEvent>(
      onListen: _startAttempt,
      onCancel: cancel,
    );
  }

  final int maxRetries;
  final ChatGeneration Function() create;

  late final StreamController<ChatGenerationEvent> _controller;
  ChatGeneration? _current;
  StreamSubscription<ChatGenerationEvent>? _sub;
  Timer? _retryTimer;
  int _attempt = 0;
  bool _emittedOutput = false;
  bool _cancelled = false;

  @override
  Stream<ChatGenerationEvent> get events => _controller.stream;

  static bool _isRetryable(Object error) {
    if (error is! ChatFailure) return false;
    if (error.kind == ChatFailureKind.timeout ||
        error.kind == ChatFailureKind.rateLimited ||
        error.kind == ChatFailureKind.interrupted) {
      return true;
    }
    if (error.kind == ChatFailureKind.request) {
      final code = error.statusCode;
      return code == null || code == 429 || (code >= 500 && code <= 599);
    }
    return false;
  }

  void _startAttempt() {
    _retryTimer = null;
    if (_cancelled || _controller.isClosed) return;
    final gen = create();
    _current = gen;
    _sub = gen.events.listen(
      (event) {
        if (_cancelled || _controller.isClosed) return;
        if (event is ChatTextDelta || event is ChatReasoningDelta) {
          _emittedOutput = true;
        }
        _controller.add(event);
      },
      onError: (Object error, StackTrace stack) {
        if (_cancelled || _controller.isClosed) return;
        if (!_emittedOutput && _attempt < maxRetries && _isRetryable(error)) {
          _attempt++;
          final delayMs = (600 * (1 << (_attempt - 1))).clamp(600, 5000);
          _sub?.cancel();
          _sub = null;
          _current = null;
          _retryTimer = Timer(Duration(milliseconds: delayMs), _startAttempt);
          return;
        }
        _controller.addError(error, stack);
        _controller.close();
      },
      onDone: () {
        if (_cancelled || _controller.isClosed) return;
        if (_retryTimer != null) return;
        _controller.close();
      },
      cancelOnError: true,
    );
  }

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    final sub = _sub;
    final current = _current;
    _sub = null;
    _current = null;
    unawaited(sub?.cancel());
    current?.cancel();
    if (!_controller.isClosed) {
      unawaited(_controller.close());
    }
  }
}

final class _HttpChatGeneration implements ChatGeneration {
  _HttpChatGeneration(
    this._settings,
    this._connection,
    List<ChatMessage> messages,
    this._sampling, {
    this._pluginScope,
    this._options,
  })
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
  final PluginModelGenerationScope? _pluginScope;
  final NyxGenerationOptions? _options;
  bool get _allowToolCalls => _options?.tools.isNotEmpty == true;
  PluginGenerationQuotaLease? _pluginLease;
  late final _usage =
      _settings.usageStatsRepository != null || _pluginScope != null
      ? ChatResponseUsage(_connection.protocol)
      : null;
  ({String modelId, Stopwatch duration})? _requestTiming;
  // 构造时取得调用链用途；路由与插件包装同步调用，用途不会串到其他请求。
  final UsagePurpose? _usagePurpose = currentUsagePurpose();
  late final _splitter = ChatReasoningSplitter(
    maxInputCodeUnits: _settings.maxContentBytes,
  );
  late final StreamController<ChatGenerationEvent> _controller;
  StreamingHttpTransport? _transport;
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
  void Function()? _cancelErrorSnippet;
  bool _stopped = false;
  bool _cancelled = false;
  bool _paused = false;
  bool _bodyPaused = false;
  bool _emitting = false;
  bool _outputClosed = false;
  bool _responseAccepted = false;
  bool _generationStarted = false;
  bool _completed = false;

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
      var prepared = messages;
      if (messages.any((m) => m.images.isNotEmpty)) {
        prepared = await _settings.images.fitRequest(
          messages,
          fits: (candidate) {
            if (_stopped) throw const ChatFailure(ChatFailureKind.interrupted);
            try {
              return _encodeRequest(connection, candidate).length <=
                  _settings.maxRequestBytes;
            } on ChatFailure catch (e) {
              if (e.kind != ChatFailureKind.requestTooLarge) rethrow;
              return false;
            }
          },
        );
        if (_stopped) return;
      }
      final bytes = _encodeRequest(connection, prepared);
      final stream = connection.streaming;
      final url = NativeChatProtocolCodec.endpoint(connection, stream: stream);
      _pluginLease = _pluginScope?.acquire();
      final transport =
          _settings._transportFactory?.call() ??
          PackageHttpStreamingTransport(
            clientFactory: _settings._clientFactory,
          );
      // A supplied factory may synchronously cancel this generation.
      if (_stopped) {
        transport.close();
        return;
      }
      _transport = transport;
      final total = _totalTimeout(connection);
      final headerWait = stream
          ? _settings.headerTimeout
          : (_settings.startTimeout > _settings.headerTimeout
                ? _settings.startTimeout
                : _settings.headerTimeout);
      _headersTimer = Timer(_bounded(headerWait, total), _timeout);
      _totalTimer = Timer(total, _timeout);
      final headers = {
        'Accept': stream ? 'text/event-stream' : 'application/json',
        'Content-Type': 'application/json; charset=utf-8',
        ...NativeChatProtocolCodec.headers(connection),
      };
      if (_settings.usageStatsRepository != null) {
        _requestTiming = (
          modelId: connection.modelId,
          duration: Stopwatch()..start(),
        );
      }
      final response = await transport.post(
        url,
        headers: headers,
        bodyBytes: bytes,
      );
      _headersTimer?.cancel();
      if (_stopped) return;
      if (response == null) throw const ChatFailure(ChatFailureKind.request);
      _responseAccepted = response.statusCode == 200;
      var failure = switch (response.statusCode) {
        200 => null,
        401 || 403 => ChatFailureKind.authentication,
        404 => ChatFailureKind.endpointNotFound,
        413 => ChatFailureKind.requestTooLarge,
        429 => ChatFailureKind.rateLimited,
        >= 300 && < 400 => ChatFailureKind.redirect,
        _ => ChatFailureKind.request,
      };
      int? reportedContextLimit;
      if (response.statusCode == 400 ||
          response.statusCode == 413 ||
          response.statusCode == 422) {
        final snippet = await _readBoundedErrorSnippet(transport.takeBody());
        if (_stopped) return;
        final overflow = inspectContextOverflowError(
          snippet,
          statusCode: response.statusCode,
        );
        if (overflow.isOverflow) {
          failure = ChatFailureKind.requestTooLarge;
          reportedContextLimit = overflow.reportedLimit;
        }
      }
      final contentType = _mediaType(response.headers['content-type']);
      final isJson =
          contentType == 'application/json' || (!stream && contentType == null);
      final isSse =
          contentType == 'text/event-stream' || (stream && contentType == null);
      if (failure != null ||
          (response.contentLength ?? 0) > _settings.maxResponseBytes ||
          !isJson && !isSse) {
        // 只记录固定失败分类、状态码与整型上限，不输出服务商原始错误体或请求头。
        developer.log(
          'HTTP generation failed: status=${response.statusCode} '
          'kind=${(failure ?? ChatFailureKind.invalidResponse).name}'
          '${reportedContextLimit == null ? '' : ' limit=$reportedContextLimit'}',
          name: 'Nyx.generation',
        );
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
          reportedContextLimit: reportedContextLimit,
        );
      }
      _resetIdle();
      if (isJson) {
        _jsonBody = BytesBuilder(copy: false);
        _jsonResponseBytes = 0;
        _listenBody(
          transport.takeBody(),
          onChunk: _addJsonChunk,
          onDone: _finishJsonBody,
        );
      } else {
        if (connection.protocol == ModelProtocol.openAiChat) {
          _parser = ChatCompletionSseParser(
            allowToolCalls: _allowToolCalls,
            usage: _usage,
            maxResponseBytes: _settings.maxResponseBytes,
            maxEventBytes: _settings.maxEventBytes,
            maxContentBytes: _settings.maxContentBytes,
            maxReasoningBytes: _settings.maxReasoningBytes,
          );
          _listenBody(
            transport.takeBody(),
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
            allowToolCalls: _allowToolCalls,
            usage: _usage,
            maxResponseBytes: _settings.maxResponseBytes,
            maxEventBytes: _settings.maxEventBytes,
            maxContentBytes: _settings.maxContentBytes,
            maxReasoningBytes: _settings.maxReasoningBytes,
          );
          _listenBody(
            transport.takeBody(),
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
    } on PluginGenerationQuotaException {
      // 本地配额不携带 HTTP 状态码，路由不会因此尝试备用模型。
      _fail(const ChatFailure(ChatFailureKind.rateLimited));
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
        options: _options,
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
      json(message.openAiMessage);
    }
    sink.add(
      utf8.encode(
        connection.streaming ? '],"stream":true' : '],"stream":false',
      ),
    );
    if (connection.streaming &&
        _usage != null &&
        !connection.extraBody.containsKey('stream_options')) {
      sink.add(utf8.encode(',"stream_options":{"include_usage":true}'));
    }
    for (final MapEntry(:key, :value)
        in NativeChatProtocolCodec.openAiThinkingFields(connection).entries) {
      sink.add(utf8.encode(',"$key":'));
      json(value);
    }
    // Only what was chosen is sent; everything else is the provider's default.
    for (final MapEntry(:key, :value) in <String, num?>{
      if (!_sampling.omitMaxTokens)
        'max_tokens': _sampling.maxTokens ?? _settings.maxTokens,
      'temperature': _sampling.temperature,
      'top_p': _sampling.topP,
      'frequency_penalty': _sampling.frequencyPenalty,
      'presence_penalty': _sampling.presencePenalty,
      'top_k': _sampling.topK,
      'min_p': _sampling.minP,
      'repetition_penalty': _sampling.repetitionPenalty,
      'seed': _sampling.seed,
    }.entries) {
      if (value == null ||
          !value.isFinite ||
          // 0 是采样关闭的写法，不是合法的核采样概率、Top K 或重复惩罚值。
          (key == 'top_p' || key == 'top_k' || key == 'repetition_penalty') &&
              value <= 0 ||
          connection.extraBody.containsKey(key)) {
        continue;
      }
      sink.add(utf8.encode(',"$key":'));
      json(value);
    }
    if (_sampling.stop case final stop?
        when stop.isNotEmpty && !connection.extraBody.containsKey('stop')) {
      sink.add(utf8.encode(',"stop":'));
      json(stop);
    }
    final extras = {
      for (final entry in connection.extraBody.entries)
        if (_options?.isEmpty != false ||
            !const {
              'response_format',
              'tools',
              'tool_choice',
              'parallel_tool_calls',
            }.contains(entry.key))
          entry.key: entry.value,
      ...?_options?.toRequestBody(),
    };
    for (final entry in extras.entries) {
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
              allowToolCalls: _allowToolCalls,
              maxContentBytes: _settings.maxContentBytes,
              maxReasoningBytes: _settings.maxReasoningBytes,
            ).parse(responseBytes, usage: _usage)
          : NativeChatJsonParser(
              allowToolCalls: _allowToolCalls,
              maxContentBytes: _settings.maxContentBytes,
              maxReasoningBytes: _settings.maxReasoningBytes,
            ).parse(responseBytes, _connection.protocol, usage: _usage);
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
        case ChatCompleted(:final reason, :final toolCalls):
          yield* _splitter.close();
          // Both parsers count raw content. An inline thought is not a reply,
          // so apply the same empty-result rules after separating it.
          if (!_splitter.hasContent && toolCalls.isEmpty) {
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
          // 监听者可能在收到完成事件时同步取消订阅，先定案统计结果。
          _completed = event is ChatCompleted;
          if (_completed) _usage?.markComplete();
          _addEvent(event);
        } finally {
          _emitting = false;
        }
        if (_completed) _stop();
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

  /// 连接设置了请求超时时，以它作为整次请求的上限；否则沿用默认总时限。
  Duration _totalTimeout(ModelConnection connection) =>
      switch (connection.requestTimeoutSeconds) {
        final seconds? => Duration(seconds: seconds),
        null => _settings.totalTimeout,
      };

  static Duration _bounded(Duration value, Duration limit) =>
      value > limit ? limit : value;

  void _resetIdle() {
    _idleTimer?.cancel();
    final wait = _generationStarted
        ? _settings.idleTimeout
        : _settings.startTimeout;
    _idleTimer = Timer(_bounded(wait, _totalTimeout(_connection)), _timeout);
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
    if (_requestTiming case (:final modelId, :final duration)) {
      duration.stop();
      final usage = _usage!;
      unawaited(
        _recordUsage(
          UsageRecord.reported(
            timestamp: DateTime.now(),
            modelId: modelId,
            protocol: switch (usage.protocol) {
              ModelProtocol.openAiChat => UsageProtocol.openAi,
              ModelProtocol.anthropicMessages => UsageProtocol.anthropic,
              ModelProtocol.geminiGenerateContent => UsageProtocol.gemini,
            },
            inputTokens: usage.inputTokens,
            outputTokens: usage.outputTokens,
            totalTokens: usage.totalTokens,
            durationMilliseconds: duration.elapsedMilliseconds,
            success: _completed,
            purpose: _usagePurpose,
          ),
        ),
      );
    }
    _pending = null;
    _parser = null;
    _nativeParser = null;
    _jsonBody = null;
    _jsonResponseBytes = 0;
    _headersTimer?.cancel();
    _idleTimer?.cancel();
    _totalTimer?.cancel();
    final cancelErrorSnippet = _cancelErrorSnippet;
    _cancelErrorSnippet = null;
    cancelErrorSnippet?.call();
    final body = _body;
    _body = null;
    if (body != null) _cancelBody(body);
    final transport = _transport;
    _transport = null;
    try {
      transport?.close();
    } catch (_) {
      // A cleanup diagnostic must not leak or prevent stream completion.
    } finally {
      final pluginLease = _pluginLease;
      _pluginLease = null;
      pluginLease?.finish(reportedTotalTokens: _usage?.totalTokens);
    }
  }

  Future<void> _recordUsage(UsageRecord record) async {
    try {
      await _settings.usageStatsRepository!.record(record);
    } catch (_) {
      // 本地统计写入失败不能改变生成结果，也不能泄漏请求数据。
      developer.log('无法写入用量账本', name: 'Nyx.usage');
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

  /// 有界读取错误响应前 8 KiB，仅用于本地识别上下文超限与整型上限，不外泄原文。
  Future<String> _readBoundedErrorSnippet(Stream<List<int>> body) async {
    if (_stopped) return '';
    const maxBytes = 8 * 1024;
    final builder = BytesBuilder(copy: false);
    final completer = Completer<String>();
    StreamSubscription<List<int>>? sub;
    Timer? timer;
    void finish({bool cancelSubscription = false}) {
      timer?.cancel();
      timer = null;
      _cancelErrorSnippet = null;
      final activeSub = sub;
      sub = null;
      if (cancelSubscription && activeSub != null) {
        _cancelBody(activeSub);
      }
      if (!completer.isCompleted) {
        completer.complete(
          utf8.decode(builder.takeBytes(), allowMalformed: true),
        );
      }
    }

    _cancelErrorSnippet = () => finish(cancelSubscription: true);
    timer = Timer(const Duration(seconds: 2), () {
      finish(cancelSubscription: true);
    });
    sub = body.listen(
      (chunk) {
        if (completer.isCompleted || _stopped) {
          finish(cancelSubscription: true);
          return;
        }
        final remaining = maxBytes - builder.length;
        if (remaining <= 0) return;
        if (chunk.length <= remaining) {
          builder.add(chunk);
        } else {
          builder.add(chunk.sublist(0, remaining));
        }
        if (builder.length >= maxBytes) {
          finish(cancelSubscription: true);
        }
      },
      onError: (Object _) => finish(),
      onDone: finish,
      cancelOnError: true,
    );
    return completer.future;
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
