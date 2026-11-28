// 验证真实请求格式、推理分离、空值头省略、隐私边界、暂停、超时、取消和传输清理的稳定行为。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/data/repositories/http_chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';

const _connection = ModelConnection(
  baseUrl: 'https://example.invalid/custom/v1',
  apiKey: 'test-secret-not-a-real-key',
  modelId: 'test-model',
);
const _messages = [
  ChatMessage(role: ChatMessageRole.system, content: 'private instruction'),
  ChatMessage(role: ChatMessageRole.user, content: 'private 你好 question'),
  ChatMessage(
    role: ChatMessageRole.assistant,
    content: 'private previous reply',
  ),
  ChatMessage(role: ChatMessageRole.user, content: 'private follow-up'),
];

void main() {
  test('reasoning fields and split inline tags stay separate from reply', () async {
    final source = [
      _chunk(reasoning: 'field ', text: ' \n<TH'),
      _chunk(text: 'INK>inline'),
      _chunk(text: ' thought</th'),
      _chunk(text: 'ink>\r\n'),
      _chunk(text: ' \tanswer <think>literal</think>', finish: 'stop'),
    ].join();
    final bytes = utf8.encode(source);
    final client = _ProbeClient((_) async => http.StreamedResponse(
      Stream.fromIterable(bytes.map((byte) => [byte])), 200,
    ));
    final result = await _collect(_generate(client));
    expect(result.values, [
      ('reasoning', 'field '),
      ('reasoning', 'inline'),
      ('reasoning', ' thought'),
      'answer <think>literal</think>',
      ChatFinishReason.stop,
    ]);
    expect(result.errors, isEmpty);
    expect(client.closes, 1);
  });

  test('reasoning-only inline replies use the existing empty-result reasons', () async {
    for (final text in ['<think>private', '<think>private</thi', '<think>private</think>\n ']) {
      for (final entry in {
        'stop': ChatFailureKind.emptyResponse,
        'length': ChatFailureKind.length,
        'content_filter': ChatFailureKind.contentFilter,
      }.entries) {
        final client = _ProbeClient((_) async => _response(_chunk(text: text, finish: entry.key)));
        final result = await _collect(_generate(client));
        _expectFailure(result, entry.value, hasPartial: true);
        expect(result.events.whereType<ChatTextDelta>(), isEmpty);
        expect(result.events.whereType<ChatCompleted>(), isEmpty);
        expect(result.events.whereType<ChatReasoningDelta>().map((event) => event.text).join(),
            text.endsWith('</thi') ? 'private</thi' : 'private');
        expect((result.errors.single as ChatFailure).phase, ChatFailurePhase.responseAccepted);
      }
    }
  });

  test('completion releases undecided prefix first and preserves truncation', () async {
    for (final reason in ['stop', 'length']) {
      final client = _ProbeClient((_) async => _response(_chunk(text: ' \n<thi', finish: reason)));
      final result = await _collect(_generate(client));
      expect(result.values, [' \n<thi', reason == 'stop' ? ChatFinishReason.stop : ChatFinishReason.length]);
      expect(result.errors, isEmpty);
    }
  });

  test('completion waits for a paused residual prefix and cancellation wins', () async {
    for (final cancel in [false, true]) {
      final client = _ProbeClient(
        (_) async => _response(_chunk(text: '<thi', finish: 'stop')),
      );
      final generation = _generate(client);
      final result = _Result();
      final paused = Completer<void>();
      final done = Completer<void>();
      late StreamSubscription<ChatGenerationEvent> subscription;
      subscription = generation.events.listen((event) {
        result.events.add(event);
        if (event is ChatTextDelta) {
          subscription.pause();
          paused.complete();
        }
      }, onError: result.errors.add, onDone: done.complete);
      await paused.future;
      expect(result.values, ['<thi']);
      if (cancel) {
        generation.cancel();
      }
      subscription.resume();
      await done.future.timeout(const Duration(seconds: 1));
      expect(result.values, ['<thi', if (!cancel) ChatFinishReason.stop]);
      expect(result.errors, isEmpty);
      expect(client.closes, 1);
    }
  });

  test('cancellation discards a buffered opening prefix without releasing it', () async {
    final body = StreamController<List<int>>();
    final client = _ProbeClient(
      (_) async => http.StreamedResponse(body.stream, 200),
    );
    final generation = _generate(client);
    final result = _Result();
    final done = Completer<void>();
    generation.events.listen(
      result.events.add,
      onError: result.errors.add,
      onDone: done.complete,
    );
    await client.sent.future;
    body.add(utf8.encode(_chunk(text: ' \n<thi')));
    await _turn();
    expect(result.values, isEmpty);
    generation.cancel();
    await done.future.timeout(const Duration(seconds: 1));
    expect(result.values, isEmpty);
    expect(result.errors, isEmpty);
    expect(client.closes, 1);
    await body.close();
  });

  test('EOF and malformed events release only previously accepted residual text', () async {
    for (final malformed in [false, true]) {
      final client = _ProbeClient((_) async => _response(
        '${_chunk(text: '<thi')}${malformed ? 'data: {bad}\n\n' : ''}',
      ));
      final result = await _collect(_generate(client));
      _expectFailure(result, malformed ? ChatFailureKind.invalidResponse : ChatFailureKind.interrupted,
          hasPartial: true);
      expect(result.values, ['<thi']);
    }
  });

  test('body error and timeout flush opening or closing prefix before failure', () async {
    for (final timeout in [false, true]) {
      for (final inline in [false, true]) {
        final body = StreamController<List<int>>();
        body.add(utf8.encode(_chunk(text: inline ? '<think>private</thi' : '<thi')));
        if (!timeout) {
          body.addError(StateError('private body error'));
        }
        final client = _ProbeClient((_) async => http.StreamedResponse(body.stream, 200));
        final result = await _collect(HttpChatGenerationRepository(
          clientFactory: () => client,
          startTimeout: const Duration(milliseconds: 20),
          idleTimeout: const Duration(milliseconds: 20),
        ).generate(connection: _connection, messages: _messages));
        _expectFailure(result, timeout ? ChatFailureKind.timeout : ChatFailureKind.interrupted,
            hasPartial: true);
        expect(result.values, inline
            ? [('reasoning', 'private'), ('reasoning', '</thi')]
            : ['<thi']);
        expect(client.closes, 1);
        await body.close();
      }
    }
  });

  test('configured reasoning byte limit reaches the parser independently', () async {
    final client = _ProbeClient((_) async => _response(
      '${_chunk(reasoning: '你')}${_chunk(reasoning: '好', text: 'x')}',
    ));
    final result = await _collect(HttpChatGenerationRepository(
      clientFactory: () => client, maxReasoningBytes: 5, maxContentBytes: 1,
    ).generate(connection: _connection, messages: _messages));
    _expectFailure(result, ChatFailureKind.responseTooLarge, hasPartial: true);
    expect(result.values, [('reasoning', '你')]);
    expect(client.closes, 1);
  });

  test('pause after reasoning preserves same-event reply or cancellation drops it', () async {
    for (final inline in [false, true]) {
      for (final cancel in [false, true]) {
        final client = _ProbeClient((_) async => _response(inline
            ? _chunk(text: '<think>private</think>answer', finish: 'stop')
            : _chunk(reasoning: 'private', text: 'answer', finish: 'stop')));
        final generation = _generate(client);
        final result = _Result();
        final paused = Completer<void>();
        final done = Completer<void>();
        late StreamSubscription<ChatGenerationEvent> subscription;
        subscription = generation.events.listen((event) {
          result.events.add(event);
          if (event is ChatReasoningDelta) {
            subscription.pause();
            paused.complete();
          }
        }, onError: result.errors.add, onDone: done.complete);
        await paused.future;
        expect(result.values, [('reasoning', 'private')]);
        if (cancel) {
          generation.cancel();
        }
        subscription.resume();
        await done.future.timeout(const Duration(seconds: 1));
        expect(result.values, [
          ('reasoning', 'private'),
          if (!cancel) ...['answer', ChatFinishReason.stop],
        ]);
        expect(result.errors, isEmpty);
        expect(client.closes, 1);
      }
    }
  });

  test('cancel inside reasoning callback suppresses same-event text and finish', () async {
    for (final inline in [false, true]) {
      final client = _ProbeClient((_) async => _response(inline
          ? _chunk(text: '<think>private</think>answer', finish: 'stop')
          : _chunk(reasoning: 'private', text: 'answer', finish: 'stop')));
      final generation = _generate(client);
      final result = _Result();
      final done = Completer<void>();
      generation.events.listen((event) {
        result.events.add(event);
        generation.cancel();
      }, onError: result.errors.add, onDone: done.complete);
      await done.future.timeout(const Duration(seconds: 1));
      expect(result.values, [('reasoning', 'private')]);
      expect(result.errors, isEmpty);
    }
  });

  test('failure tail can pause and cancel without leaking its held error', () async {
    for (final cancel in [false, true]) {
      final client = _ProbeClient((_) async => _response(_chunk(text: '<thi')));
      final generation = _generate(client);
      final result = _Result();
      final paused = Completer<void>();
      final done = Completer<void>();
      late StreamSubscription<ChatGenerationEvent> subscription;
      subscription = generation.events.listen((event) {
        result.events.add(event);
        subscription.pause();
        paused.complete();
      }, onError: result.errors.add, onDone: done.complete);
      await paused.future;
      expect(result.values, ['<thi']);
      expect(result.errors, isEmpty);
      if (cancel) {
        generation.cancel();
      }
      subscription.resume();
      await done.future.timeout(const Duration(seconds: 1));
      expect(result.values, ['<thi']);
      if (cancel) {
        expect(result.errors, isEmpty);
      } else {
        expect((result.errors.single as ChatFailure).kind, ChatFailureKind.interrupted);
      }
    }
  });

  test('cancel after a paused timeout drops pending tag suffix and failure', () async {
    final body = StreamController<List<int>>();
    body.add(utf8.encode(_chunk(text: '<think>private</thi')));
    final client = _ProbeClient((_) async => http.StreamedResponse(body.stream, 200));
    final generation = HttpChatGenerationRepository(
      clientFactory: () => client,
      startTimeout: const Duration(milliseconds: 20),
      idleTimeout: const Duration(milliseconds: 20),
    ).generate(connection: _connection, messages: _messages);
    final result = _Result();
    final paused = Completer<void>();
    final done = Completer<void>();
    late StreamSubscription<ChatGenerationEvent> subscription;
    subscription = generation.events.listen((event) {
      result.events.add(event);
      subscription.pause();
      paused.complete();
    }, onError: result.errors.add, onDone: done.complete);
    await paused.future;
    await (client.request! as http.AbortableRequest).abortTrigger;
    generation.cancel();
    subscription.resume();
    await done.future.timeout(const Duration(seconds: 1));
    expect(result.values, [('reasoning', 'private')]);
    expect(result.errors, isEmpty);
    await body.close();
  });

  test('custom headers replace Bearer case insensitively and preserve transport headers', () async {
    for (final name in ['Authorization', 'authorization', 'AUTHORIZATION']) {
      final client = _ProbeClient((_) async => _response(_answer));
      final result = await _collect(HttpChatGenerationRepository(clientFactory: () => client).generate(
        connection: ModelConnection(
          baseUrl: _connection.baseUrl, apiKey: _connection.apiKey, modelId: _connection.modelId,
          headers: {name: 'custom-secret', 'X-Gateway-Key': 'private-header'},
        ),
        messages: _messages,
      ));
      expect(result.errors, isEmpty);
      final request = client.request! as http.Request;
      expect(request.headers['Authorization'], 'custom-secret');
      expect(request.headers.keys.where((key) => key.toLowerCase() == 'authorization'), hasLength(1));
      expect(request.headers['X-Gateway-Key'], 'private-header');
      expect(request.headers['Accept'], 'text/event-stream');
      expect(request.headers['Content-Type'], 'application/json; charset=utf-8');
      expect(request.body, isNot(contains('custom-secret')));
      expect(request.body, isNot(contains('private-header')));
    }
  });

  test('empty custom headers are omitted and do not replace Bearer', () async {
    for (final key in ['', _connection.apiKey]) {
      final client = _ProbeClient((_) async => _response(_answer));
      final result = await _collect(HttpChatGenerationRepository(clientFactory: () => client).generate(
        connection: ModelConnection(
          baseUrl: _connection.baseUrl, apiKey: key, modelId: _connection.modelId,
          headers: const {
            'authorization': '',
            'X-Empty': '',
            'X-Key': 'custom-secret',
          },
        ), messages: _messages,
      ));
      expect(result.errors, isEmpty);
      expect(
        client.request!.headers['Authorization'],
        key.isEmpty ? isNull : 'Bearer $key',
      );
      expect(
        client.request!.headers.containsKey('X-Empty'),
        isFalse,
      );
      expect(client.request!.headers['X-Key'], 'custom-secret');
    }
  });

  test('extra body overrides every sampling field once and carries JSON values', () async {
    final client = _ProbeClient((_) async => _response(_answer));
    const extra = <String, Object?>{
      'temperature': 0.2, 'top_p': null, 'max_tokens': 33,
      'frequency_penalty': 0.8, 'presence_penalty': -0.8,
      'top_k': 5, 'reasoning_effort': 'high', 'enable_thinking': true,
      'options': {'model': 'nested-allowed', 'values': [1, false, null]},
      'escaped"key': 'private-body 你好\n',
    };
    final result = await _collect(HttpChatGenerationRepository(clientFactory: () => client).generate(
      connection: ModelConnection(
        baseUrl: _connection.baseUrl, apiKey: '', modelId: _connection.modelId,
        extraBody: extra,
      ), messages: _messages,
      sampling: const SamplingParameters(
        temperature: 1, topP: 0.9, maxTokens: 800,
        frequencyPenalty: 0.1, presencePenalty: 0.2,
      ),
    ));
    expect(result.errors, isEmpty);
    final wire = (client.request! as http.Request).body;
    final body = jsonDecode(wire) as Map<String, dynamic>;
    expect(body['model'], _connection.modelId);
    expect(body['messages'], hasLength(_messages.length));
    expect(body['stream'], isTrue);
    for (final entry in extra.entries) {
      expect(body[entry.key], entry.value);
      expect('${jsonEncode(entry.key)}:'.allMatches(wire), hasLength(1));
    }
    expect(body, hasLength(3 + extra.length));
  });

  test('explicit extra max_tokens survives sampling omission', () async {
    final client = _ProbeClient((_) async => _response(_answer));
    final result = await _collect(HttpChatGenerationRepository(clientFactory: () => client).generate(
      connection: ModelConnection(
        baseUrl: _connection.baseUrl, apiKey: '', modelId: _connection.modelId,
        extraBody: const {'max_tokens': 17},
      ), messages: _messages, sampling: const SamplingParameters(omitMaxTokens: true),
    ));
    expect(result.errors, isEmpty);
    expect(jsonDecode((client.request! as http.Request).body)['max_tokens'], 17);
  });

  test('unsafe headers and bodies fail as invalid connection before network', () async {
    var creations = 0;
    final repository = HttpChatGenerationRepository(clientFactory: () {
      creations++;
      throw StateError('must not connect');
    });
    for (final parameters in <(Map<String, String>, Map<String, Object?>)>[
      ({'Content-Type': 'private-header'}, {}),
      ({'X-Key': 'private-header\r\n'}, {}),
      ({'X-Key': 'one', 'x-key': 'two'}, {}),
      ({}, {'model': 'private-body'}),
      ({}, {'messages': []}),
      ({}, {'stream': false}),
      ({}, {'value': double.nan}),
      ({}, {'value': List.filled(8192, 'x').join()}),
    ]) {
      final result = await _collect(repository.generate(connection: ModelConnection(
        baseUrl: _connection.baseUrl, apiKey: '', modelId: _connection.modelId,
        headers: parameters.$1, extraBody: parameters.$2,
      ), messages: _messages));
      _expectFailure(result, ChatFailureKind.invalidConnection);
    }
    expect(creations, 0);
  });

  test('extra body counts against complete request byte limit with exact boundary', () async {
    final connection = ModelConnection(
      baseUrl: _connection.baseUrl, apiKey: '', modelId: _connection.modelId,
      extraBody: {'options': List.filled(500, '你\u0000').join()},
    );
    final first = _ProbeClient((_) async => _response(_answer));
    expect((await _collect(HttpChatGenerationRepository(clientFactory: () => first).generate(
      connection: connection, messages: _messages,
    ))).errors, isEmpty);
    final length = (first.request! as http.Request).bodyBytes.length;
    final exact = _ProbeClient((_) async => _response(_answer));
    expect((await _collect(HttpChatGenerationRepository(
      clientFactory: () => exact, maxRequestBytes: length,
    ).generate(connection: connection, messages: _messages))).errors, isEmpty);
    var creations = 0;
    final tooSmall = HttpChatGenerationRepository(
      maxRequestBytes: length - 1,
      clientFactory: () {
        creations++;
        throw StateError('must not connect');
      },
    );
    _expectFailure(await _collect(tooSmall.generate(connection: connection, messages: _messages)), ChatFailureKind.requestTooLarge);
    expect(creations, 0);
  });

  test('custom header and body contents never escape transport failures', () async {
    final client = _ProbeClient((_) => throw StateError('private-header private-body'));
    final result = await _collect(HttpChatGenerationRepository(clientFactory: () => client).generate(
      connection: ModelConnection(
        baseUrl: _connection.baseUrl, apiKey: '', modelId: _connection.modelId,
        headers: const {'X-Key': 'private-header'}, extraBody: const {'options': 'private-body'},
      ), messages: _messages,
    ));
    _expectFailure(result, ChatFailureKind.request);
    expect(client.closes, 1);
  });

  test('explicit omission bypasses transport max token fallback', () async {
    final client = _ProbeClient((_) async => _response(_answer));
    final repository = HttpChatGenerationRepository(clientFactory: () => client, maxTokens: 800);
    await _collect(repository.generate(connection: _connection, messages: _messages,
      sampling: const SamplingParameters(omitMaxTokens: true)));
    expect(jsonDecode((client.request! as http.Request).body).containsKey('max_tokens'), isFalse);
  });
  test(
    'const defaults are bounded and request limit cannot exceed 1 MiB',
    () {
      const repository = HttpChatGenerationRepository();
      expect(repository.headerTimeout, const Duration(seconds: 90));
      expect(repository.startTimeout, const Duration(minutes: 5));
      expect(repository.idleTimeout, const Duration(seconds: 90));
      expect(repository.totalTimeout, const Duration(minutes: 20));
      expect(repository.maxTokens, 1024);
      expect(repository.maxRequestBytes, 1024 * 1024);
      expect(repository.maxResponseBytes, 4 * 1024 * 1024);
      expect(repository.maxEventBytes, 64 * 1024);
      expect(repository.maxContentBytes, 512 * 1024);
      expect(repository.maxReasoningBytes, 1024 * 1024);
      const enlarged = HttpChatGenerationRepository(
        maxRequestBytes: 8 * 1024 * 1024,
      );
      expect(enlarged.maxRequestBytes, 1024 * 1024);
    },
  );

  test(
    'listening starts one private POST with the normalized path and body',
    () async {
      final client = _ProbeClient((_) async => _response(_answer));
      var creations = 0;
      final repository = HttpChatGenerationRepository(
        clientFactory: () {
          creations++;
          return client;
        },
      );
      final messages = [..._messages];
      final generation = repository.generate(
        connection: const ModelConnection(
          baseUrl: ' https://example.invalid/custom/v1/// ',
          apiKey: ' test-secret-not-a-real-key ',
          modelId: ' test-model ',
        ),
        messages: messages,
      );
      messages.clear();
      expect(creations, 0);
      expect(client.sends, 0);
      final events = generation.events;
      expect(events.isBroadcast, isFalse);
      final result = await _collect(generation);
      expect(result.values, ['answer', ChatFinishReason.stop]);
      expect(result.errors, isEmpty);
      expect(creations, 1);
      expect(client.sends, 1);
      final request = client.request! as http.AbortableRequest;
      expect(request.method, 'POST');
      expect(request.url.toString(), '${_connection.baseUrl}/chat/completions');
      expect(request.url.hasQuery, isFalse);
      expect(request.followRedirects, isFalse);
      expect(request.maxRedirects, 0);
      expect(request.headers, {
        'Accept': 'text/event-stream',
        'Content-Type': 'application/json; charset=utf-8',
        'Authorization': 'Bearer ${_connection.apiKey}',
      });
      expect(jsonDecode(utf8.decode(request.bodyBytes)), {
        'model': 'test-model',
        'messages': _messages
            .map((m) => {'role': m.role.value, 'content': m.content})
            .toList(),
        'stream': true,
        'max_tokens': 1024,
      });
      expect(
        utf8.decode(request.bodyBytes),
        isNot(contains(_connection.apiKey)),
      );
      expect(
        utf8.decode(request.bodyBytes),
        isNot(contains(_connection.baseUrl)),
      );
      for (final message in _messages) {
        expect(request.url.toString(), isNot(contains(message.content)));
        expect(request.headers.toString(), isNot(contains(message.content)));
      }
      expect(request.abortTrigger, isNotNull);
      await request.abortTrigger;
      expect(client.closes, 1);
      expect(() => events.listen((_) {}), throwsStateError);
      generation.cancel();
      generation.cancel();
      expect(client.closes, 1);
    },
  );

  test(
    'local no-key connection omits authorization and allows configured tokens',
    () async {
      final client = _ProbeClient((_) async => _response(_answer));
      final result = await _collect(
        HttpChatGenerationRepository(
          clientFactory: () => client,
          maxTokens: 7,
        ).generate(
          connection: const ModelConnection(
            baseUrl: 'http://127.0.0.1:8080',
            apiKey: '',
            modelId: 'local',
          ),
          messages: _messages,
        ),
      );
      expect(result.errors, isEmpty);
      expect(
        client.request!.url.toString(),
        'http://127.0.0.1:8080/chat/completions',
      );
      expect(client.request!.headers.containsKey('Authorization'), isFalse);
      expect(
        jsonDecode((client.request! as http.Request).body)['max_tokens'],
        7,
      );
      expect(client.closes, 1);
    },
  );

  test('chosen sampling values are sent, everything else is left out', () async {
    Future<Map<String, dynamic>> body(SamplingParameters sampling) async {
      final client = _ProbeClient((_) async => _response(_answer));
      final result = await _collect(
        HttpChatGenerationRepository(clientFactory: () => client).generate(
          connection: _connection,
          messages: _messages,
          sampling: sampling,
        ),
      );
      expect(result.errors, isEmpty);
      return (jsonDecode((client.request! as http.Request).body) as Map)
          .cast<String, dynamic>()
        ..remove('model')
        ..remove('messages');
    }

    expect(
      await body(
        const SamplingParameters(
          temperature: 0.85,
          topP: 1,
          frequencyPenalty: -0.5,
          presencePenalty: 0,
          maxTokens: 600,
        ),
      ),
      {
        'stream': true,
        'max_tokens': 600,
        'temperature': 0.85,
        'top_p': 1.0,
        'frequency_penalty': -0.5,
        'presence_penalty': 0.0,
      },
    );
    expect(await body(const SamplingParameters(topP: 0.9)), {
      'stream': true,
      'max_tokens': 1024,
      'top_p': 0.9,
    });
    // 预设中的 0 表示关闭核采样；OpenAI 兼容接口要求 (0, 1]，因此不发送。
    expect(await body(const SamplingParameters(topP: 0)), {
      'stream': true,
      'max_tokens': 1024,
    });
    // A value that is not a number never reaches the wire.
    expect(await body(const SamplingParameters(temperature: double.nan)), {
      'stream': true,
      'max_tokens': 1024,
    });
  });

  test('invalid connection is rejected before creating a client', () async {
    var creations = 0;
    final repository = HttpChatGenerationRepository(
      clientFactory: () {
        creations++;
        throw StateError('must not connect');
      },
    );
    for (final connection in [
      const ModelConnection(baseUrl: '', apiKey: '', modelId: 'm'),
      const ModelConnection(
        baseUrl: 'http://example.invalid/v1',
        apiKey: 'key',
        modelId: 'm',
      ),
      const ModelConnection(
        baseUrl: 'https://user:pass@example.invalid',
        apiKey: '',
        modelId: 'm',
      ),
      const ModelConnection(
        baseUrl: 'https://example.invalid?key=secret',
        apiKey: '',
        modelId: 'm',
      ),
      const ModelConnection(
        baseUrl: 'https://example.invalid#secret',
        apiKey: '',
        modelId: 'm',
      ),
      ModelConnection(
        baseUrl: _connection.baseUrl,
        apiKey: 'key\r\ninjected',
        modelId: 'm',
      ),
      ModelConnection(baseUrl: _connection.baseUrl, apiKey: 'key', modelId: ''),
      ModelConnection(
        baseUrl: _connection.baseUrl,
        apiKey: '',
        modelId: 'bad model',
      ),
    ]) {
      final result = await _collect(
        repository.generate(connection: connection, messages: _messages),
      );
      _expectFailure(result, ChatFailureKind.invalidConnection);
    }
    expect(creations, 0);
  });

  test(
    'all non-success statuses are redacted and never retried or redirected',
    () async {
      for (final entry in {
        204: ChatFailureKind.request,
        301: ChatFailureKind.redirect,
        302: ChatFailureKind.redirect,
        307: ChatFailureKind.redirect,
        308: ChatFailureKind.redirect,
        400: ChatFailureKind.request,
        401: ChatFailureKind.authentication,
        403: ChatFailureKind.authentication,
        404: ChatFailureKind.endpointNotFound,
        429: ChatFailureKind.rateLimited,
        500: ChatFailureKind.request,
        503: ChatFailureKind.request,
      }.entries) {
        var cancelled = 0;
        final body = StreamController<List<int>>(onCancel: () => cancelled++);
        body.add(utf8.encode('private error ${_connection.apiKey}'));
        final client = _ProbeClient(
          (_) async => http.StreamedResponse(
            body.stream,
            entry.key,
            headers: {'location': 'https://redirect.invalid/private'},
          ),
        );
        final result = await _collect(_generate(client));
        _expectFailure(result, entry.value);
        expect(client.sends, 1);
        expect(client.closes, 1);
        expect(cancelled, 1);
        await (client.request! as http.AbortableRequest).abortTrigger;
        await body.close();
      }
    },
  );

  test('factory and send errors do not leak diagnostics', () async {
    final factoryResult = await _collect(
      HttpChatGenerationRepository(
        clientFactory: () => throw StateError('private ${_connection.apiKey}'),
      ).generate(connection: _connection, messages: _messages),
    );
    _expectFailure(factoryResult, ChatFailureKind.request);
    for (final syncError in [false, true]) {
      final client = _ProbeClient((_) {
        final error = StateError('private ${_connection.apiKey}');
        if (syncError) throw error;
        return Future.error(error);
      });
      _expectFailure(
        await _collect(_generate(client)),
        ChatFailureKind.request,
      );
      expect(client.closes, 1);
    }
  });

  test('declared wrong content type is rejected before parsing', () async {
    for (final type in ['text/html', 'application/problem+json']) {
      final client = _ProbeClient(
        (_) async => _response(_answer, headers: {'content-type': type}),
      );
      _expectFailure(
        await _collect(_generate(client)),
        ChatFailureKind.invalidResponse,
      );
      expect(client.closes, 1);
    }
    final client = _ProbeClient(
      (_) async => _response(
        _answer,
        headers: {'content-type': 'Text/Event-Stream; charset=utf-8'},
      ),
    );
    expect((await _collect(_generate(client))).errors, isEmpty);
  });

  test(
    'case-insensitive JSON content type accepts one complete completion',
    () async {
      final bytes = utf8.encode(
        jsonEncode({
          'choices': [
            {
              'message': {
                'role': 'assistant',
                'reasoning_content': 'field ',
                'reasoning': 'ignored mirror',
                'content': ' \n<THINK>inline thought</thINK> answer',
              },
              'finish_reason': 'stop',
            },
          ],
        }),
      );
      final client = _ProbeClient(
        (_) async => http.StreamedResponse(
          Stream.fromIterable(bytes.map((byte) => [byte])),
          200,
          headers: {
            'content-type': 'Application/Json; Charset=UTF-8',
          },
        ),
      );

      final result = await _collect(_generate(client));

      expect(result.values, [
        ('reasoning', 'field '),
        ('reasoning', 'inline thought'),
        'answer',
        ChatFinishReason.stop,
      ]);
      expect(result.errors, isEmpty);
      expect(client.closes, 1);
    },
  );

  test(
    'non-streaming JSON has no partial events and resumes from pause',
    () async {
      final body = StreamController<List<int>>();
      final client = _ProbeClient(
        (_) async => http.StreamedResponse(
          body.stream,
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      final generation = _generate(client);
      final result = _Result();
      final done = Completer<void>();
      final subscription = generation.events.listen(
        result.events.add,
        onError: result.errors.add,
        onDone: done.complete,
      );
      await client.sent.future;
      await _turn();
      subscription.pause();
      await _turn();
      expect(body.isPaused, isTrue);

      body.add(
        utf8.encode(
          jsonEncode({
            'choices': [
              {
                'message': {'content': 'answer'},
                'finish_reason': 'stop',
              },
            ],
          }),
        ),
      );
      await _turn();
      expect(result.events, isEmpty);

      subscription.resume();
      await body.close();
      await done.future.timeout(const Duration(seconds: 1));
      expect(result.values, ['answer', ChatFinishReason.stop]);
      expect(result.errors, isEmpty);
      expect(client.closes, 1);
    },
  );

  test('cancelling non-streaming JSON suppresses buffered events', () async {
    final body = StreamController<List<int>>();
    final client = _ProbeClient(
      (_) async => http.StreamedResponse(
        body.stream,
        200,
        headers: {'content-type': 'application/json'},
      ),
    );
    final generation = _generate(client);
    final result = _Result();
    final done = Completer<void>();
    generation.events.listen(
      result.events.add,
      onError: result.errors.add,
      onDone: done.complete,
    );
    await client.sent.future;
    await _turn();
    body.add(
      utf8.encode(
        jsonEncode({
          'choices': [
            {
              'message': {'content': 'must not escape'},
              'finish_reason': 'stop',
            },
          ],
        }),
      ),
    );
    await _turn();
    expect(result.events, isEmpty);

    generation.cancel();
    await done.future.timeout(const Duration(seconds: 1));
    expect(result.events, isEmpty);
    expect(result.errors, isEmpty);
    expect(client.closes, 1);
    await body.close();
  });

  test(
    'chunked UTF-8 and partial length/filter responses cross the transport',
    () async {
      for (final entry in {
        'stop': ChatFinishReason.stop,
        'length': ChatFinishReason.length,
        'content_filter': ChatFinishReason.contentFilter,
      }.entries) {
        final bytes = utf8.encode(
          '${_chunk(text: '你好')}${_chunk(finish: entry.key)}',
        );
        final client = _ProbeClient(
          (_) async => http.StreamedResponse(
            Stream.fromIterable(bytes.map((byte) => [byte])),
            200,
          ),
        );
        final result = await _collect(_generate(client));
        expect(result.values, ['你好', entry.value]);
        expect(result.errors, isEmpty);
        expect(client.closes, 1);
      }
    },
  );

  test(
    'parser failures preserve typed categories and close the client',
    () async {
      for (final entry in {
        '': ChatFailureKind.interrupted,
        _chunk(text: 'partial'): ChatFailureKind.interrupted,
        'data: [DONE]\n\n': ChatFailureKind.emptyResponse,
        _chunk(finish: 'content_filter'): ChatFailureKind.contentFilter,
        _chunk(finish: 'length'): ChatFailureKind.length,
        'data: {private-not-json}\n\n': ChatFailureKind.invalidResponse,
        'data: {"error":{"message":"private"}}\n\n': ChatFailureKind.request,
        _chunk(finish: 'tool_calls'): ChatFailureKind.unsupportedResponse,
      }.entries) {
        final client = _ProbeClient((_) async => _response(entry.key));
        _expectFailure(
          await _collect(_generate(client)),
          entry.value,
          hasPartial: entry.key == _chunk(text: 'partial'),
        );
        expect(client.closes, 1);
      }
      final client = _ProbeClient(
        (_) async => http.StreamedResponse(Stream.value([0xff, 10]), 200),
      );
      _expectFailure(
        await _collect(_generate(client)),
        ChatFailureKind.invalidResponse,
      );
      expect(client.closes, 1);
    },
  );

  test(
    'complete JSON failures keep their kind and use the accepted phase',
    () async {
      for (final entry in {
        jsonEncode({
          'error': {'message': 'private ${_connection.apiKey}'},
        }): ChatFailureKind.request,
        jsonEncode({'choices': const []}): ChatFailureKind.invalidResponse,
        jsonEncode({
          'choices': [
            {
              'message': {'content': 'private'},
              'finish_reason': 'tool_calls',
            },
          ],
        }): ChatFailureKind.unsupportedResponse,
      }.entries) {
        final client = _ProbeClient(
          (_) async => _response(
            entry.key,
            headers: {'content-type': 'application/json'},
          ),
        );
        final result = await _collect(_generate(client));
        _expectFailure(result, entry.value);
        expect(
          (result.errors.single as ChatFailure).phase,
          ChatFailurePhase.responseAccepted,
        );
        expect(result.errors.single.toString(), isNot(contains('private')));
        expect(
          result.errors.single.toString(),
          isNot(contains(_connection.apiKey)),
        );
        expect(client.closes, 1);
      }
    },
  );

  test(
    'body errors become redacted interruptions while preserving partial text',
    () async {
      final body = StreamController<List<int>>();
      body.add(utf8.encode(_chunk(text: 'partial')));
      body.addError(StateError('private transport ${_connection.apiKey}'));
      final client = _ProbeClient(
        (_) async => http.StreamedResponse(body.stream, 200),
      );
      final result = await _collect(_generate(client));
      _expectFailure(result, ChatFailureKind.interrupted, hasPartial: true);
      expect(result.values, ['partial']);
      expect(client.closes, 1);
      await body.close();
    },
  );

  test('request encoding bounds UTF-8, JSON escaping and message count before network', () async {
    var creations = 0;
    final repository = HttpChatGenerationRepository(
      maxRequestBytes: 256,
      clientFactory: () {
        creations++;
        throw StateError('must not connect');
      },
    );
    for (final messages in [
      [
        ChatMessage(
          role: ChatMessageRole.user,
          content: List.filled(1000, 'x').join(),
        ),
      ],
      [
        ChatMessage(
          role: ChatMessageRole.user,
          content: List.filled(100, '你').join(),
        ),
      ],
      [
        ChatMessage(
          role: ChatMessageRole.user,
          content: List.filled(100, '\u0000').join(),
        ),
      ],
      List.filled(
        1000,
        const ChatMessage(role: ChatMessageRole.user, content: ''),
      ),
    ]) {
      _expectFailure(
        await _collect(
          repository.generate(connection: _connection, messages: messages),
        ),
        ChatFailureKind.requestTooLarge,
      );
    }
    expect(creations, 0);
  });

  test(
    'exact encoded request limit succeeds and one byte less fails',
    () async {
      final first = _ProbeClient((_) async => _response(_answer));
      expect((await _collect(_generate(first))).errors, isEmpty);
      final size = (first.request! as http.Request).bodyBytes.length;
      for (final limit in [size, size - 1]) {
        final client = _ProbeClient((_) async => _response(_answer));
        final result = await _collect(
          HttpChatGenerationRepository(
            clientFactory: () => client,
            maxRequestBytes: limit,
          ).generate(connection: _connection, messages: _messages),
        );
        if (limit == size) {
          expect(result.errors, isEmpty);
          expect(client.sends, 1);
          expect(client.closes, 1);
        } else {
          _expectFailure(result, ChatFailureKind.requestTooLarge);
          expect(client.sends, 0);
          expect(client.closes, 0);
        }
      }
    },
  );

  test(
    'response length and streamed byte limits both abort and close',
    () async {
      for (final contentType in [
        null,
        'text/event-stream',
        'application/json',
      ]) {
        for (final declared in [false, true]) {
          var cancellations = 0;
          final body = StreamController<List<int>>(
            onCancel: () => cancellations++,
          );
          if (declared) {
            body.add(const []);
          } else {
            body.add(List.filled(64, 120));
            body.add(List.filled(65, 120));
          }
          final headers = contentType == null
              ? const <String, String>{}
              : <String, String>{'content-type': contentType};
          final client = _ProbeClient(
            (_) async => http.StreamedResponse(
              body.stream,
              200,
              headers: headers,
              contentLength: declared ? 129 : null,
            ),
          );
          final result = await _collect(
            HttpChatGenerationRepository(
              clientFactory: () => client,
              maxResponseBytes: 128,
            ).generate(connection: _connection, messages: _messages),
          );
          _expectFailure(result, ChatFailureKind.responseTooLarge);
          expect(cancellations, 1);
          expect(client.closes, 1);
          await (client.request! as http.AbortableRequest).abortTrigger;
          await body.close();
        }
      }
    },
  );

  test(
    'event and accumulated content limits propagate without buffered excess',
    () async {
      final eventClient = _ProbeClient(
        (_) async => _response(List.filled(33, 'x').join()),
      );
      _expectFailure(
        await _collect(
          HttpChatGenerationRepository(
            clientFactory: () => eventClient,
            maxEventBytes: 32,
          ).generate(connection: _connection, messages: _messages),
        ),
        ChatFailureKind.responseTooLarge,
      );
      expect(eventClient.closes, 1);
      final contentClient = _ProbeClient(
        (_) async => _response('${_chunk(text: '你')}${_chunk(text: '好')}'),
      );
      final result = await _collect(
        HttpChatGenerationRepository(
          clientFactory: () => contentClient,
          maxContentBytes: 5,
        ).generate(connection: _connection, messages: _messages),
      );
      _expectFailure(
        result,
        ChatFailureKind.responseTooLarge,
        hasPartial: true,
      );
      expect(result.values, ['你']);
      expect(contentClient.closes, 1);
    },
  );

  test('header deadline finishes even if send ignores abort and never resolves', () async {
    final headers = Completer<http.StreamedResponse>();
    final client = _ProbeClient((_) => headers.future);
    final result = await _collect(
      HttpChatGenerationRepository(
        clientFactory: () => client,
        headerTimeout: const Duration(milliseconds: 20),
      ).generate(connection: _connection, messages: _messages),
    );
    _expectFailure(result, ChatFailureKind.timeout);
    expect(client.closes, 1);
    await (client.request! as http.AbortableRequest).abortTrigger;
    // Late headers are disposed without resuming generation or leaking errors.
    var discarded = 0;
    final late = StreamController<List<int>>(onCancel: () => discarded++);
    headers.complete(http.StreamedResponse(late.stream, 200));
    await _turn();
    expect(discarded, 1);
    expect(client.closes, 1);
    await late.close();
  });

  test(
    'idle deadline covers first byte and silence after partial text',
    () async {
      for (final partial in [false, true]) {
        final body = StreamController<List<int>>();
        if (partial) body.add(utf8.encode(_chunk(text: 'partial')));
        final client = _ProbeClient(
          (_) async => http.StreamedResponse(body.stream, 200),
        );
        final result = await _collect(
          HttpChatGenerationRepository(
            clientFactory: () => client,
            startTimeout: const Duration(milliseconds: 20),
            idleTimeout: const Duration(milliseconds: 20),
          ).generate(connection: _connection, messages: _messages),
        );
        _expectFailure(result, ChatFailureKind.timeout, hasPartial: partial);
        if (partial) expect(result.values, ['partial']);
        expect(client.closes, 1);
        await (client.request! as http.AbortableRequest).abortTrigger;
        await body.close();
      }
    },
  );

  test('empty byte chunks cannot keep the idle deadline alive', () async {
    final body = StreamController<List<int>>();
    final client = _ProbeClient(
      (_) async => http.StreamedResponse(body.stream, 200),
    );
    final pulse = Timer.periodic(
      const Duration(milliseconds: 2),
      (_) => body.add([]),
    );
    try {
      _expectFailure(
        await _collect(
          HttpChatGenerationRepository(
            clientFactory: () => client,
            startTimeout: const Duration(milliseconds: 20),
            idleTimeout: const Duration(milliseconds: 20),
          ).generate(connection: _connection, messages: _messages),
        ),
        ChatFailureKind.timeout,
      );
      expect(client.closes, 1);
    } finally {
      pulse.cancel();
      await body.close();
    }
  });

  test(
    'first generated delta replaces the start deadline with the idle deadline',
    () async {
      final body = StreamController<List<int>>();
      body.add(utf8.encode(_chunk(text: 'partial')));
      final client = _ProbeClient(
        (_) async => http.StreamedResponse(body.stream, 200),
      );
      final clock = Stopwatch()..start();
      final result = await _collect(
        HttpChatGenerationRepository(
          clientFactory: () => client,
          startTimeout: const Duration(seconds: 1),
          idleTimeout: const Duration(milliseconds: 20),
        ).generate(connection: _connection, messages: _messages),
      );
      _expectFailure(result, ChatFailureKind.timeout, hasPartial: true);
      expect(result.values, ['partial']);
      expect(clock.elapsedMilliseconds, lessThan(500));
      expect(client.closes, 1);
      await (client.request! as http.AbortableRequest).abortTrigger;
      await body.close();
    },
  );

  test(
    'total deadline bounds stalled headers independently of header deadline',
    () async {
      final headers = Completer<http.StreamedResponse>();
      final client = _ProbeClient((_) => headers.future);
      _expectFailure(
        await _collect(
          HttpChatGenerationRepository(
            clientFactory: () => client,
            totalTimeout: const Duration(milliseconds: 20),
          ).generate(connection: _connection, messages: _messages),
        ),
        ChatFailureKind.timeout,
      );
      expect(client.closes, 1);
      headers.completeError(StateError('private late header failure'));
      await _turn();
    },
  );

  test(
    'total deadline still expires during continuous SSE heartbeats',
    () async {
      final body = StreamController<List<int>>();
      final client = _ProbeClient(
        (_) async => http.StreamedResponse(body.stream, 200),
      );
      final pulse = Timer.periodic(
        const Duration(milliseconds: 5),
        (_) => body.add(utf8.encode(': h\n\n')),
      );
      try {
        _expectFailure(
          await _collect(
            HttpChatGenerationRepository(
              clientFactory: () => client,
              idleTimeout: const Duration(milliseconds: 200),
              totalTimeout: const Duration(milliseconds: 40),
            ).generate(connection: _connection, messages: _messages),
          ),
          ChatFailureKind.timeout,
        );
        expect(client.closes, 1);
      } finally {
        pulse.cancel();
        await body.close();
      }
    },
  );

  test(
    'cancel before listening and immediately after listening never starts HTTP',
    () async {
      for (final beforeListen in [true, false]) {
        var creations = 0;
        final generation = HttpChatGenerationRepository(
          clientFactory: () {
            creations++;
            throw StateError('must not start');
          },
        ).generate(connection: _connection, messages: _messages);
        if (beforeListen) generation.cancel();
        final collected = _collect(generation);
        generation.cancel();
        generation.cancel();
        final result = await collected;
        expect(result.values, isEmpty);
        expect(result.errors, isEmpty);
        expect(creations, 0);
      }
    },
  );

  test(
    'synchronous cancellation closes output and client during stalled headers',
    () async {
      for (final cancelSubscription in [false, true]) {
        final headers = Completer<http.StreamedResponse>();
        final client = _ProbeClient((_) => headers.future);
        final generation = _generate(client);
        final done = Completer<void>();
        final events = <Object>[];
        final subscription = generation.events.listen(
          events.add,
          onError: events.add,
          onDone: done.complete,
        );
        await client.sent.future;
        if (cancelSubscription) {
          await subscription.cancel().timeout(const Duration(seconds: 1));
        } else {
          expect(generation.cancel, returnsNormally);
          expect(client.closes, 1);
          generation.cancel();
          await done.future.timeout(const Duration(seconds: 1));
        }
        expect(client.closes, 1);
        await (client.request! as http.AbortableRequest).abortTrigger;
        headers.completeError(StateError('private aborted headers'));
        await _turn();
        expect(events, isEmpty);
        expect(client.closes, 1);
      }
    },
  );

  test('cancel in a delta callback suppresses later events in the same chunk', () async {
    final client = _ProbeClient(
      (_) async => _response(
        '${_chunk(text: 'first')}${_chunk(text: 'must not appear')}${_chunk(finish: 'stop')}',
      ),
    );
    final generation = _generate(client);
    final done = Completer<void>();
    final events = <ChatGenerationEvent>[];
    final errors = <Object>[];
    generation.events.listen(
      (event) {
        events.add(event);
        generation.cancel();
        generation.cancel();
        expect(client.closes, 1);
      },
      onError: errors.add,
      onDone: done.complete,
    );
    await done.future.timeout(const Duration(seconds: 1));
    expect(events, hasLength(1));
    expect((events.single as ChatTextDelta).text, 'first');
    expect(errors, isEmpty);
    expect(client.closes, 1);
  });

  test('subscription cancellation during the body aborts and closes', () async {
    final body = StreamController<List<int>>();
    body.add(utf8.encode(_chunk(text: 'partial')));
    final client = _ProbeClient(
      (_) async => http.StreamedResponse(body.stream, 200),
    );
    final received = Completer<void>();
    final subscription = _generate(client).events
        .listen((_) => received.complete());
    await received.future;
    await subscription.cancel().timeout(const Duration(seconds: 1));
    expect(client.closes, 1);
    await (client.request! as http.AbortableRequest).abortTrigger;
    await body.close();
  });

  test('cancelling paused output discards unconsumed same-chunk deltas', () async {
    final client = _ProbeClient(
      (_) async => _response(
        '${_chunk(text: 'first')}${_chunk(text: 'second')}${_chunk(finish: 'stop')}',
      ),
    );
    final generation = _generate(client);
    final done = Completer<void>();
    final paused = Completer<void>();
    final values = <ChatGenerationEvent>[];
    final errors = <Object>[];
    late StreamSubscription<ChatGenerationEvent> subscription;
    subscription = generation.events.listen(
      (event) {
        values.add(event);
        subscription.pause();
        paused.complete();
      },
      onError: errors.add,
      onDone: done.complete,
    );
    await paused.future;
    generation.cancel();
    expect(client.closes, 1);
    subscription.resume();
    await done.future.timeout(const Duration(seconds: 1));
    expect(values, hasLength(1));
    expect(errors, isEmpty);
  });

  test(
    'cancel suppresses timeout failures held while output is paused',
    () async {
      final body = StreamController<List<int>>();
      final client = _ProbeClient(
        (_) async => http.StreamedResponse(body.stream, 200),
      );
      final generation = HttpChatGenerationRepository(
        clientFactory: () => client,
        startTimeout: const Duration(milliseconds: 20),
        idleTimeout: const Duration(milliseconds: 20),
      ).generate(connection: _connection, messages: _messages);
      final done = Completer<void>();
      final values = <Object>[];
      final subscription = generation.events.listen(
        values.add,
        onError: values.add,
        onDone: done.complete,
      );
      subscription.pause();
      await client.sent.future;
      await (client.request! as http.AbortableRequest).abortTrigger;
      expect(client.closes, 1);
      generation.cancel();
      subscription.resume();
      await done.future.timeout(const Duration(seconds: 1));
      expect(values, isEmpty);
      await body.close();
    },
  );

  test('resume preserves unconsumed deltas and terminal completion', () async {
    final client = _ProbeClient(
      (_) async => _response(
        '${_chunk(text: 'first')}${_chunk(text: 'second')}${_chunk(finish: 'stop')}',
      ),
    );
    final generation = _generate(client);
    final done = Completer<void>();
    final result = _Result();
    late StreamSubscription<ChatGenerationEvent> subscription;
    subscription = generation.events.listen(
      (event) {
        result.events.add(event);
        if (result.events.length == 1) {
          subscription.pause(Future<void>.delayed(Duration.zero));
        }
      },
      onError: result.errors.add,
      onDone: done.complete,
    );
    await done.future.timeout(const Duration(seconds: 1));
    expect(result.values, ['first', 'second', ChatFinishReason.stop]);
    expect(result.errors, isEmpty);
    expect(client.closes, 1);
  });

  test(
    'repeated pauses within one chunk still resume later network chunks',
    () async {
      final client = _ProbeClient(
        (_) async => http.StreamedResponse(
          Stream.fromIterable([
            utf8.encode('${_chunk(text: 'one')}${_chunk(text: 'two')}'),
            utf8.encode('${_chunk(text: 'three')}${_chunk(finish: 'stop')}'),
          ]),
          200,
        ),
      );
      final done = Completer<void>();
      final result = _Result();
      late StreamSubscription<ChatGenerationEvent> subscription;
      subscription = _generate(client).events.listen(
        (event) {
          result.events.add(event);
          if (event is ChatTextDelta) {
            subscription.pause(Future<void>.delayed(Duration.zero));
          }
        },
        onError: result.errors.add,
        onDone: done.complete,
      );
      await done.future.timeout(const Duration(seconds: 1));
      expect(result.values, ['one', 'two', 'three', ChatFinishReason.stop]);
      expect(result.errors, isEmpty);
      expect(client.closes, 1);
    },
  );

  test(
    'a reentrant client factory cancellation closes without sending',
    () async {
      final client = _ProbeClient((_) async => _response(_answer));
      late ChatGeneration generation;
      generation = HttpChatGenerationRepository(
        clientFactory: () {
          generation.cancel();
          return client;
        },
      ).generate(connection: _connection, messages: _messages);
      final result = await _collect(generation);
      expect(result.values, isEmpty);
      expect(result.errors, isEmpty);
      expect(client.sends, 0);
      expect(client.closes, 1);
    },
  );

  test(
    'generations own separate clients and cancellation is isolated',
    () async {
      final headers = Completer<http.StreamedResponse>();
      final clients = [
        _ProbeClient((_) => headers.future),
        _ProbeClient((_) async => _response(_answer)),
      ];
      var index = 0;
      final repository = HttpChatGenerationRepository(
        clientFactory: () => clients[index++],
      );
      final first = repository.generate(
        connection: _connection,
        messages: _messages,
      );
      final firstResult = _collect(first);
      await clients.first.sent.future;
      final secondResult = _collect(
        repository.generate(connection: _connection, messages: _messages),
      );
      first.cancel();
      expect((await firstResult).values, isEmpty);
      expect((await secondResult).values, ['answer', ChatFinishReason.stop]);
      expect(clients.map((client) => client.closes), [1, 1]);
      headers.complete(_response(_answer));
      await _turn();
    },
  );

  test(
    'normal chunks refresh idle deadline and header deadline stops at headers',
    () async {
      final body = StreamController<List<int>>();
      final client = _ProbeClient(
        (_) async => http.StreamedResponse(body.stream, 200),
      );
      final generation = HttpChatGenerationRepository(
        clientFactory: () => client,
        headerTimeout: const Duration(milliseconds: 5),
        startTimeout: const Duration(milliseconds: 200),
        idleTimeout: const Duration(milliseconds: 200),
      ).generate(connection: _connection, messages: _messages);
      final collected = _collect(generation);
      final pulse = Timer.periodic(
        const Duration(milliseconds: 10),
        (_) => body.add(utf8.encode(': h\n\n')),
      );
      try {
        await Future<void>.delayed(const Duration(milliseconds: 240));
        body.add(utf8.encode(_answer));
        final result = await collected;
        expect(result.values, ['answer', ChatFinishReason.stop]);
        expect(result.errors, isEmpty);
        expect(client.closes, 1);
      } finally {
        pulse.cancel();
        await body.close();
      }
    },
  );

  test('completion evidence closes without waiting for body EOF', () async {
    for (final terminal in ['data: [DONE]\n\n', _chunk(finish: 'stop')]) {
      final body = StreamController<List<int>>();
      body.add(utf8.encode('${_chunk(text: 'answer')}$terminal'));
      final client = _ProbeClient(
        (_) async => http.StreamedResponse(body.stream, 200),
      );
      final result = await _collect(_generate(client));
      expect(result.values, ['answer', ChatFinishReason.stop]);
      expect(result.errors, isEmpty);
      expect(client.closes, 1);
      await body.close();
    }
  });

  test(
    'cleanup errors and stalled body cancellation cannot delay output close',
    () async {
      for (final throwCancellation in [true, false]) {
        final cleanup = Completer<void>();
        final body = StreamController<List<int>>(
          onCancel: () {
            if (throwCancellation) throw StateError('private cancel failure');
            return cleanup.future;
          },
        );
        body.add(utf8.encode(_answer));
        final client = _ProbeClient(
          (_) async => http.StreamedResponse(body.stream, 200),
        )..throwOnClose = true;
        final result = await _collect(_generate(client));
        expect(result.values, ['answer', ChatFinishReason.stop]);
        expect(result.errors, isEmpty);
        expect(client.closes, 1);
        if (!throwCancellation) cleanup.complete();
        await body.close();
      }
    },
  );
}

const _answer =
    'data: {"choices":[{"delta":{"content":"answer"},"finish_reason":"stop"}]}\n\n';

ChatGeneration _generate(_ProbeClient client) =>
    HttpChatGenerationRepository(clientFactory: () => client)
        .generate(connection: _connection, messages: _messages);

http.StreamedResponse _response(String data, {Map<String, String>? headers}) =>
    http.StreamedResponse(
      Stream.value(utf8.encode(data)),
      200,
      headers: headers ?? {},
    );

String _chunk({String? text, String? finish, String? reasoning}) =>
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': ?text, 'reasoning_content': ?reasoning},
          'finish_reason': finish,
        },
      ],
    })}\n\n';

Future<void> _turn() => Future<void>.delayed(Duration.zero);

Future<_Result> _collect(ChatGeneration generation) async {
  final result = _Result();
  final done = Completer<void>();
  generation.events.listen(
    result.events.add,
    onError: (Object error, StackTrace stack) {
      result.errors.add(error);
      result.stacks.add(stack);
    },
    onDone: done.complete,
  );
  await done.future.timeout(const Duration(seconds: 2));
  return result;
}

void _expectFailure(
  _Result result,
  ChatFailureKind kind, {
  bool hasPartial = false,
}) {
  if (!hasPartial) expect(result.values, isEmpty);
  expect(result.errors, hasLength(1));
  expect(
    result.errors.single,
    isA<ChatFailure>().having((f) => f.kind, 'kind', kind),
  );
  expect(result.errors.single.toString(), 'ChatFailure(${kind.name})');
  expect(result.stacks.single.toString(), isNot(contains('private')));
  expect(result.stacks.single.toString(), isNot(contains(_connection.apiKey)));
}

final class _Result {
  final events = <ChatGenerationEvent>[];
  final errors = <Object>[];
  final stacks = <StackTrace>[];
  List<Object> get values => events
      .map(
        (event) => switch (event) {
          ChatReasoningDelta(:final text) => ('reasoning', text),
          ChatTextDelta(:final text) => text,
          ChatCompleted(:final reason) => reason,
        },
      )
      .toList();
}

final class _ProbeClient extends http.BaseClient {
  _ProbeClient(this.respond);
  final Future<http.StreamedResponse> Function(http.BaseRequest) respond;
  final sent = Completer<void>();
  http.BaseRequest? request;
  int sends = 0;
  int closes = 0;
  bool throwOnClose = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest value) {
    sends++;
    request = value;
    if (!sent.isCompleted) sent.complete();
    return respond(value);
  }

  @override
  void close() {
    closes++;
    if (throwOnClose) throw StateError('private cleanup ${_connection.apiKey}');
  }
}
