// 经生成仓库发送一条 "Hi" 测试连接，首个 token 即取消，并截取脱敏后的服务端错误摘要。
import 'dart:async';
import 'dart:convert';

import 'package:nyx/core/network/streaming_http_transport.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/stories/data/repositories/http_chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';

import '../../domain/models/model_connection.dart';
import '../../domain/models/model_connection_test.dart';
import '../../domain/repositories/model_connection_tester.dart';

typedef ConnectionTestRepositoryFactory =
    ChatGenerationRepository Function(
      StreamingHttpTransport Function() transportFactory,
    );

/// Each run builds its own generation repository around a transport that
/// keeps a bounded copy of rejected response bodies for the failure summary.
final class GenerationConnectionTester implements ModelConnectionTester {
  const GenerationConnectionTester({
    this.createRepository = _defaultRepository,
    this.createTransport = _defaultTransport,
    this.timeout = const Duration(seconds: 30),
    this.maxTokens = 16,
  });

  static const prompt = 'Hi';
  static const excerptLength = 40;
  static const summaryLength = 160;

  final ConnectionTestRepositoryFactory createRepository;
  final StreamingHttpTransport Function() createTransport;
  final Duration timeout;
  final int maxTokens;

  static ChatGenerationRepository _defaultRepository(
    StreamingHttpTransport Function() transportFactory,
  ) => HttpChatGenerationRepository(transportFactory: transportFactory);

  static StreamingHttpTransport _defaultTransport() =>
      PackageHttpStreamingTransport();

  @override
  ModelConnectionTestRun start(ModelConnection connection) =>
      _GenerationTestRun(this, connection).._begin();
}

final class _GenerationTestRun implements ModelConnectionTestRun {
  _GenerationTestRun(this._settings, this._connection);

  final GenerationConnectionTester _settings;
  final ModelConnection _connection;
  final _completer = Completer<ModelConnectionTestResult?>();
  final _clock = Stopwatch();
  _CapturingTransport? _transport;
  ChatGeneration? _generation;
  StreamSubscription<ChatGenerationEvent>? _subscription;
  Timer? _timer;

  @override
  Future<ModelConnectionTestResult?> get result => _completer.future;

  void _begin() {
    _clock.start();
    _timer = Timer(
      _settings.timeout,
      () => _finish(
        const ModelConnectionTestFailure(ModelConnectionTestFailureKind.timeout),
      ),
    );
    try {
      final generation = _settings
          .createRepository(() {
            final transport = _CapturingTransport(_settings.createTransport());
            _transport = transport;
            return transport;
          })
          .generate(
            connection: _connection,
            messages: const [
              ChatMessage(
                role: ChatMessageRole.user,
                content: GenerationConnectionTester.prompt,
              ),
            ],
            sampling: SamplingParameters(maxTokens: _settings.maxTokens),
          );
      _generation = generation;
      _subscription = generation.events.listen(
        _event,
        onError: (Object error, StackTrace _) => _finish(_failure(error)),
        onDone: () => _finish(
          const ModelConnectionTestFailure(
            ModelConnectionTestFailureKind.emptyReply,
          ),
        ),
      );
    } catch (_) {
      _finish(
        const ModelConnectionTestFailure(ModelConnectionTestFailureKind.request),
      );
    }
  }

  void _event(ChatGenerationEvent event) {
    switch (event) {
      case ChatTextDelta(:final text):
        if (text.isNotEmpty) _succeed(text);
      // 思考模型可能在 16 token 内只输出思考内容，同样说明连接可用。
      case ChatReasoningDelta(:final text):
        if (text.isNotEmpty) _succeed('思考：$text');
      case ChatCompleted():
        _succeed('');
    }
  }

  void _succeed(String text) => _finish(
    ModelConnectionTestSuccess(
      firstTokenLatency: _clock.elapsed,
      excerpt: _truncate(
        text.replaceAll(RegExp(r'\s+'), ' ').trim(),
        GenerationConnectionTester.excerptLength,
      ),
    ),
  );

  ModelConnectionTestResult _failure(Object error) {
    if (error is! ChatFailure) {
      return const ModelConnectionTestFailure(
        ModelConnectionTestFailureKind.request,
      );
    }
    // 回复因长度截断说明请求已被接受，连接本身可用。
    if (error.kind == ChatFailureKind.length) return _successWithoutText();
    final transport = _transport;
    final status = error.statusCode ?? transport?.statusCode;
    final body = transport?.errorBody;
    final summary = body == null ? null : _summary(body);
    final mentionsModel =
        body != null &&
        RegExp(
          r'model_not_found|model not found|no such model|model .{0,80}does not exist',
          caseSensitive: false,
        ).hasMatch(body);
    final kind = switch (error.kind) {
      _ when mentionsModel => ModelConnectionTestFailureKind.modelNotFound,
      ChatFailureKind.invalidConnection =>
        ModelConnectionTestFailureKind.invalidConnection,
      ChatFailureKind.authentication =>
        ModelConnectionTestFailureKind.unauthorized,
      ChatFailureKind.endpointNotFound =>
        ModelConnectionTestFailureKind.modelNotFound,
      ChatFailureKind.rateLimited => ModelConnectionTestFailureKind.rateLimited,
      ChatFailureKind.redirect => ModelConnectionTestFailureKind.redirect,
      ChatFailureKind.timeout => ModelConnectionTestFailureKind.timeout,
      ChatFailureKind.interrupted => ModelConnectionTestFailureKind.network,
      ChatFailureKind.emptyResponse ||
      ChatFailureKind.contentFilter => ModelConnectionTestFailureKind.emptyReply,
      ChatFailureKind.invalidResponse ||
      ChatFailureKind.unsupportedResponse ||
      ChatFailureKind.responseTooLarge =>
        ModelConnectionTestFailureKind.invalidResponse,
      _ when status != null && status >= 500 =>
        ModelConnectionTestFailureKind.server,
      _ when transport?.sendFailed ?? false =>
        ModelConnectionTestFailureKind.network,
      _ => ModelConnectionTestFailureKind.request,
    };
    return ModelConnectionTestFailure(
      kind,
      statusCode: status,
      summary: summary,
    );
  }

  ModelConnectionTestSuccess _successWithoutText() =>
      ModelConnectionTestSuccess(firstTokenLatency: _clock.elapsed, excerpt: '');

  /// Prefers the provider's own message field, then masks every credential.
  String? _summary(String body) {
    var text = body;
    try {
      final decoded = jsonDecode(body);
      final message = _message(decoded);
      if (message != null) text = message;
    } catch (_) {
      // 非 JSON 错误页按原文截取。
    }
    final secrets = <String>{
      _connection.apiKey.trim(),
      for (final value in _connection.headers.values) value.trim(),
    }.where((value) => value.length >= 4);
    for (final secret in secrets) {
      text = text.replaceAll(secret, '***');
    }
    text = text
        .replaceAll(RegExp(r'Bearer\s+\S+', caseSensitive: false), 'Bearer ***')
        .replaceAll(RegExp(r'\b(sk|rk|pk)-\S+'), '***')
        // 服务端常回显部分遮蔽的密钥，整段替换。
        .replaceAll(RegExp(r'\S*\*{3,}\S*'), '***')
        .replaceAll(RegExp(r'\bAIza[0-9A-Za-z_\-]{10,}'), '***')
        .replaceAll(RegExp(r'<[^>]{0,200}>'), ' ')
        .replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f\s]+'), ' ')
        .trim();
    return text.isEmpty
        ? null
        : _truncate(text, GenerationConnectionTester.summaryLength);
  }

  static String? _message(Object? value) {
    if (value is String) return value;
    if (value is List && value.isNotEmpty) return _message(value.first);
    if (value is! Map) return null;
    for (final key in const ['error', 'message', 'detail', 'msg']) {
      final found = _message(value[key]);
      if (found != null && found.trim().isNotEmpty) return found;
    }
    return null;
  }

  static String _truncate(String text, int limit) {
    final runes = text.runes;
    if (runes.length <= limit) return text;
    return '${String.fromCharCodes(runes.take(limit))}…';
  }

  void _finish(ModelConnectionTestResult? result) {
    if (_completer.isCompleted) return;
    _completer.complete(result);
    _timer?.cancel();
    _clock.stop();
    _generation?.cancel();
    final subscription = _subscription;
    _subscription = null;
    unawaited(subscription?.cancel());
  }

  @override
  void cancel() => _finish(null);
}

/// Reads at most [_limit] bytes of a rejected body before the repository
/// classifies it; accepted bodies pass through untouched.
final class _CapturingTransport implements StreamingHttpTransport {
  _CapturingTransport(this._inner);

  static const _limit = 8 * 1024;

  final StreamingHttpTransport _inner;
  int? statusCode;
  String? errorBody;
  bool sendFailed = false;

  @override
  Future<StreamingHttpResponseHead?> post(
    Uri url, {
    required Map<String, String> headers,
    required List<int> bodyBytes,
  }) async {
    final StreamingHttpResponseHead? head;
    try {
      head = await _inner.post(url, headers: headers, bodyBytes: bodyBytes);
    } catch (_) {
      sendFailed = true;
      rethrow;
    }
    if (head == null) return null;
    statusCode = head.statusCode;
    if (head.statusCode != 200) {
      errorBody = await _read(_inner.takeBody());
    }
    return head;
  }

  static Future<String?> _read(Stream<List<int>> body) async {
    final bytes = <int>[];
    final done = Completer<void>();
    late final StreamSubscription<List<int>> subscription;
    subscription = body.listen(
      (chunk) {
        bytes.addAll(chunk.take(_limit - bytes.length));
        if (bytes.length >= _limit && !done.isCompleted) done.complete();
      },
      onError: (Object _) {
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    await done.future;
    unawaited(subscription.cancel().then<void>((_) {}, onError: (Object _) {}));
    return bytes.isEmpty ? null : utf8.decode(bytes, allowMalformed: true);
  }

  @override
  Stream<List<int>> takeBody() => _inner.takeBody();

  @override
  void close() => _inner.close();
}
