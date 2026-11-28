// 验证三种协议经过真实仓库的分片、暂停取消、HTTP 分类和凭据脱敏边界。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/stories/data/repositories/http_chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';

const _secret = 'synthetic-credential-never-display';
const _messages = [ChatMessage(role: ChatMessageRole.user, content: 'synthetic prompt')];
ModelConnection _connection(ModelProtocol protocol) => ModelConnection(
  baseUrl: 'https://example.invalid/v1', apiKey: _secret, modelId: 'synthetic-model',
  protocol: protocol, headers: const {'x-private': _secret},
);
String _event(Object value) => 'data: ${jsonEncode(value)}\n\n';
String _stream(ModelProtocol protocol, {bool finish = true}) => switch (protocol) {
  ModelProtocol.openAiChat => _event({'choices': [{'delta': {'reasoning_content': '思考', 'content': '答复🙂'}, 'finish_reason': finish ? 'stop' : null}]}),
  ModelProtocol.anthropicMessages => [
    _event({'type': 'content_block_delta', 'delta': {'type': 'thinking_delta', 'thinking': '思考'}}),
    _event({'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': '答复🙂'}}),
    if (finish) _event({'type': 'message_delta', 'delta': {'stop_reason': 'end_turn'}}),
  ].join(),
  ModelProtocol.geminiGenerateContent => _event({'candidates': [{
    'content': {'parts': [{'text': '思考', 'thought': true}, {'text': '答复🙂'}]},
    if (finish) 'finishReason': 'STOP',
  }]}),
};
Object _json(ModelProtocol protocol) => switch (protocol) {
  ModelProtocol.openAiChat => {'choices': [{'message': {'role': 'assistant', 'reasoning_content': '思考', 'content': '答复🙂'}, 'finish_reason': 'stop'}]},
  ModelProtocol.anthropicMessages => {'content': [{'type': 'thinking', 'thinking': '思考'}, {'type': 'text', 'text': '答复🙂'}], 'stop_reason': 'end_turn'},
  ModelProtocol.geminiGenerateContent => {'candidates': [{'content': {'parts': [{'text': '思考', 'thought': true}, {'text': '答复🙂'}]}, 'finishReason': 'STOP'}]},
};

void main() {
  for (final protocol in ModelProtocol.values) {
    for (final (status, kind) in [
      (400, ChatFailureKind.request), (401, ChatFailureKind.authentication),
      (429, ChatFailureKind.rateLimited), (500, ChatFailureKind.request),
    ]) {
      test('$protocol HTTP $status preserves status and discards private error body', () async {
        final client = _Client((_) async => http.StreamedResponse(Stream.value(utf8.encode(
          jsonEncode({'error': {'message': _secret, 'authorization': 'Bearer $_secret'}}),
        )), status, reasonPhrase: _secret));
        final result = await _collect(_generate(client, protocol));
        result.expectFailure(kind);
        final failure = result.errors.single as ChatFailure;
        expect(failure.statusCode, status);
        expect(failure.phase, ChatFailurePhase.responseRejected);
        expect(client.closed, 1);
      });
    }

    test('$protocol bytewise SSE and JSON keep reasoning separate from body', () async {
      for (final json in [false, true]) {
        final bytes = utf8.encode(json ? jsonEncode(_json(protocol)) : _stream(protocol));
        final client = _Client((_) async => http.StreamedResponse(
          Stream.fromIterable(bytes.map((byte) => [byte])), 200,
          headers: {'content-type': json ? 'application/json' : 'text/event-stream'},
        ));
        final result = await _collect(_generate(client, protocol));
        expect(result.errors, isEmpty);
        expect(result.events.whereType<ChatReasoningDelta>().map((e) => e.text).join(), '思考');
        expect(result.events.whereType<ChatTextDelta>().map((e) => e.text).join(), '答复🙂');
        expect(result.events.whereType<ChatCompleted>().single.reason, ChatFinishReason.stop);
        expect(client.closed, 1);
      }
    });

    test('$protocol cancelling inside reasoning suppresses same-chunk body and finish', () async {
      final client = _Client((_) async => http.StreamedResponse(Stream.value(utf8.encode(_stream(protocol))), 200));
      final generation = _generate(client, protocol);
      final result = await _collect(generation, onEvent: (event) {
        if (event is ChatReasoningDelta) generation.cancel();
      });
      expect(result.events.whereType<ChatReasoningDelta>(), hasLength(1));
      expect(result.events.whereType<ChatTextDelta>(), isEmpty);
      expect(result.events.whereType<ChatCompleted>(), isEmpty);
      expect(result.errors, isEmpty);
      expect(client.closed, 1);
    });

    test('$protocol paused native events resume or are discarded on cancellation', () async {
      for (final cancel in [false, true]) {
        final client = _Client((_) async => http.StreamedResponse(Stream.value(utf8.encode(_stream(protocol))), 200));
        final generation = _generate(client, protocol);
        final paused = Completer<void>(), done = Completer<void>();
        final result = _Result();
        late StreamSubscription<ChatGenerationEvent> subscription;
        subscription = generation.events.listen((event) {
          result.events.add(event);
          if (event is ChatReasoningDelta) {
            subscription.pause();
            paused.complete();
          }
        }, onError: result.errors.add, onDone: done.complete);
        await paused.future.timeout(const Duration(seconds: 2));
        if (cancel) generation.cancel();
        subscription.resume();
        await done.future.timeout(const Duration(seconds: 2));
        expect(result.errors, isEmpty);
        expect(result.events.whereType<ChatTextDelta>(), hasLength(cancel ? 0 : 1));
        expect(result.events.whereType<ChatCompleted>(), hasLength(cancel ? 0 : 1));
        expect(client.closed, 1);
      }
    });

    test('$protocol incomplete JSON stays buffered and cancellation emits nothing', () async {
      final firstChunkRead = Completer<void>(), release = Completer<void>();
      final bytes = utf8.encode(jsonEncode(_json(protocol)));
      Stream<List<int>> body() async* {
        yield bytes.sublist(0, bytes.length ~/ 2);
        firstChunkRead.complete();
        await release.future;
        yield bytes.sublist(bytes.length ~/ 2);
      }
      final client = _Client((_) async => http.StreamedResponse(body(), 200,
        headers: {'content-type': 'application/json'}));
      final generation = _generate(client, protocol);
      final result = _Result();
      final done = Completer<void>();
      generation.events.listen(result.events.add, onError: result.errors.add, onDone: done.complete);
      await firstChunkRead.future.timeout(const Duration(seconds: 2));
      expect(result.events, isEmpty);
      generation.cancel();
      release.complete();
      await done.future.timeout(const Duration(seconds: 2));
      expect(result.events, isEmpty);
      expect(result.errors, isEmpty);
      expect(client.closed, 1);
    });

    test('$protocol rejects declared and streamed oversized responses without content', () async {
      for (final json in [false, true]) {
        for (final declared in [false, true]) {
          final client = _Client((_) async => http.StreamedResponse(Stream.value(utf8.encode(_secret)), 200,
            contentLength: declared ? 100 : null,
            headers: {'content-type': json ? 'application/json' : 'text/event-stream'}));
          final result = await _collect(HttpChatGenerationRepository(clientFactory: () => client, maxResponseBytes: 4)
            .generate(connection: _connection(protocol), messages: _messages));
          result.expectFailure(ChatFailureKind.responseTooLarge);
          expect((result.errors.single as ChatFailure).phase, ChatFailurePhase.responseAccepted);
          expect(client.closed, 1);
        }
      }
    });

    test('$protocol malformed tail keeps accepted text then reports a redacted failure', () async {
      final client = _Client((_) async => http.StreamedResponse(Stream.value(utf8.encode(
        '${_stream(protocol, finish: false)}data: $_secret\n\n',
      )), 200));
      final result = await _collect(_generate(client, protocol));
      result.expectFailure(ChatFailureKind.invalidResponse, partial: true);
      expect(result.events.whereType<ChatTextDelta>().single.text, '答复🙂');
      expect(result.events.whereType<ChatCompleted>(), isEmpty);
      expect((result.errors.single as ChatFailure).phase, ChatFailurePhase.responseAccepted);
      expect(client.closed, 1);
    });

    test('$protocol network failure and cancellation cleanup never expose secrets', () async {
      final client = _Client((_) async => throw StateError(_secret));
      final result = await _collect(_generate(client, protocol));
      result.expectFailure(ChatFailureKind.request);
      expect(client.closed, 1);
    });
  }
}

ChatGeneration _generate(_Client client, ModelProtocol protocol) =>
  HttpChatGenerationRepository(clientFactory: () => client).generate(connection: _connection(protocol), messages: _messages);

Future<_Result> _collect(ChatGeneration generation, {void Function(ChatGenerationEvent)? onEvent}) async {
  final result = _Result();
  final done = Completer<void>();
  generation.events.listen((event) {
    result.events.add(event);
    onEvent?.call(event);
  }, onError: (Object error, StackTrace stack) {
    result.errors.add(error);
    result.stacks.add(stack);
  }, onDone: done.complete);
  await done.future.timeout(const Duration(seconds: 2));
  return result;
}

final class _Result {
  final events = <ChatGenerationEvent>[];
  final errors = <Object>[];
  final stacks = <StackTrace>[];
  void expectFailure(ChatFailureKind kind, {bool partial = false}) {
    if (!partial) expect(events, isEmpty);
    expect(errors, hasLength(1));
    expect(errors.single, isA<ChatFailure>().having((e) => e.kind, 'kind', kind));
    expect(errors.single.toString(), 'ChatFailure(${kind.name})');
    expect(stacks.single.toString(), isNot(contains(_secret)));
  }
}

final class _Client extends http.BaseClient {
  _Client(this.respond);
  final Future<http.StreamedResponse> Function(http.BaseRequest) respond;
  int closed = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => respond(request);
  @override
  void close() {
    closed++;
    throw StateError(_secret);
  }
}
