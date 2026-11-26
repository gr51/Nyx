// 验证模型连接加密存储、配置校验、模型发现请求及脱敏失败处理。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nyx/core/platform/secure_value_store.dart';
import 'package:nyx/features/model_settings/data/repositories/local_model_connection_repository.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration_failure.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_mapper.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_failure.dart';

const _connection = ModelConnection(
  baseUrl: 'https://example.invalid/custom/v1',
  apiKey: 'test-secret-not-a-real-key',
  modelId: 'test-model',
);

void main() {
  test('仓库将自定义鉴权头完整传给模型目录客户端', () async {
    final client = _ProbeClient((_) async => _response({'data': []}));
    final repository = LocalModelConnectionRepository(
      clientFactory: () => client,
    );
    await repository.fetchModels(
      baseUrl: _connection.baseUrl,
      apiKey: _connection.apiKey,
      headers: {'authorization': 'custom-secret', 'X-Key': 'header-secret'},
    );
    expect(client.request!.headers['Authorization'], 'custom-secret');
    expect(client.request!.headers['X-Key'], 'header-secret');
    expect((client.request! as http.Request).bodyBytes, isEmpty);
  });

  test('无连接记录时返回空值，不创建或请求数据', () async {
    final store = _MemorySecureStore();
    var clientCreations = 0;
    final repository = LocalModelConnectionRepository(
      secureStore: store,
      clientFactory: () {
        clientCreations++;
        throw StateError('unexpected HTTP client');
      },
    );
    expect((await repository.loadConfiguration()).currentTarget, isNull);
    expect(store.readAttempts, 1);
    expect(store.writeAttempts, 0);
    expect(clientCreations, 0);
  });

  test('单条完整配置写入后校验回读，重建仓库可读回全部字段', () async {
    final store = _MemorySecureStore();
    final repository = LocalModelConnectionRepository(secureStore: store);
    await repository.commitConfiguration(
      ModelConfigurationMapper.fromLegacy(_connection),
      expectedRevision: 0,
    );
    expect(store.lastKey, LocalModelConnectionRepository.storageKey);
    expect(store.writeAttempts, 1);
    expect(store.readAttempts, 2);
    final record = jsonDecode(store.value!) as Map<String, dynamic>;
    expect(record['version'], 5);
    final providers = record['providers'] as List;
    expect(providers, hasLength(1));
    expect(providers.single['baseUrl'], _connection.baseUrl);
    expect(providers.single['apiKey'], _connection.apiKey);
    expect(providers.single['modelIds'], [_connection.modelId]);
    final reopened = LocalModelConnectionRepository(secureStore: store);
    final loaded = (await reopened.loadConfiguration()).providers.single;
    expect(loaded.baseUrl, _connection.baseUrl);
    expect(loaded.apiKey, _connection.apiKey);
    expect(loaded.modelIds, [_connection.modelId]);
    expect(loaded.toString(), isNot(contains(_connection.apiKey)));
  });

  test('损坏、错误版本和超长存储记录只返回脱敏读取错误', () async {
    for (final record in [
      'malformed ${_connection.apiKey}',
      jsonEncode({'version': 2, 'apiKey': _connection.apiKey}),
      List.filled(32769, 'x').join(),
    ]) {
      final repository = LocalModelConnectionRepository(
        secureStore: _MemorySecureStore()..value = record,
      );
      await expectLater(
        repository.loadConfiguration(),
        throwsA(_configurationFailure(ModelConfigurationFailureKind.load)),
      );
    }
    final repository = LocalModelConnectionRepository(
      secureStore: _MemorySecureStore()..failRead = true,
    );
    try {
      await repository.loadConfiguration();
      fail('A failed read must not return null');
    } on ModelConfigurationFailure catch (failure) {
      expect(failure.kind, ModelConfigurationFailureKind.load);
      expect(failure.toString(), isNot(contains(_connection.apiKey)));
    }
  });

  test('平台写入失败不报告保存成功，也不暴露底层诊断', () async {
    final store = _MemorySecureStore()..failWrite = true;
    final repository = LocalModelConnectionRepository(secureStore: store);
    try {
      await repository.commitConfiguration(
        ModelConfigurationMapper.fromLegacy(_connection),
        expectedRevision: 0,
      );
      fail('A failed platform write must not succeed');
    } on ModelConfigurationFailure catch (failure) {
      expect(failure.kind, ModelConfigurationFailureKind.save);
      expect(failure.toString(), isNot(contains(_connection.apiKey)));
    }
    expect(store.value, isNull);
  });

  test('写入回读不一致时拒绝发布成功', () async {
    final store = _MemorySecureStore()..discardWrites = true;
    final repository = LocalModelConnectionRepository(secureStore: store);
    await expectLater(
      repository.commitConfiguration(
        ModelConfigurationMapper.fromLegacy(_connection),
        expectedRevision: 0,
      ),
      throwsA(_configurationFailure(ModelConfigurationFailureKind.save)),
    );
    expect(store.writeAttempts, 1);
    expect(store.readAttempts, 2);
  });

  test('保留版本路径、仅请求models、禁用重定向并排序去重', () async {
    final store = _MemorySecureStore();
    final client = _ProbeClient(
      (_) async => _response({
        'data': [
          {'id': 'model-b'},
          {'id': 'model-a'},
          {'id': 'model-b'},
        ],
      }),
    );
    final repository = LocalModelConnectionRepository(
      secureStore: store,
      clientFactory: () => client,
    );
    final ids = await repository.fetchModels(
      baseUrl: '${_connection.baseUrl}/',
      apiKey: _connection.apiKey,
    );
    expect(ids, ['model-a', 'model-b']);
    expect(client.request?.url.toString(), '${_connection.baseUrl}/models');
    expect(client.request?.method, 'GET');
    expect(
      client.request?.headers['Authorization'],
      'Bearer ${_connection.apiKey}',
    );
    expect(client.request?.followRedirects, isFalse);
    expect(client.request?.maxRedirects, 0);
    expect(client.closed, isTrue);
    expect(store.readAttempts, 0);
    expect(store.writeAttempts, 0);
  });

  test('无密钥本地接口不发送Authorization头', () async {
    final client = _ProbeClient((_) async => _response({'data': []}));
    final repository = LocalModelConnectionRepository(
      clientFactory: () => client,
    );
    expect(
      await repository.fetchModels(
        baseUrl: 'http://127.0.0.1:8080/v1',
        apiKey: '',
      ),
      isEmpty,
    );
    expect(client.request?.headers.containsKey('Authorization'), isFalse);
    expect(client.closed, isTrue);
  });

  test('错误状态映射到可恢复类别，不解析或泄露错误正文', () async {
    for (final entry in {
      401: ModelConnectionFailureKind.authentication,
      403: ModelConnectionFailureKind.authentication,
      404: ModelConnectionFailureKind.modelsNotFound,
      429: ModelConnectionFailureKind.rateLimited,
      302: ModelConnectionFailureKind.redirect,
      500: ModelConnectionFailureKind.request,
    }.entries) {
      final client = _ProbeClient(
        (_) async => _response({
          'error': {'message': _connection.apiKey},
        }, status: entry.key),
      );
      final repository = LocalModelConnectionRepository(
        clientFactory: () => client,
      );
      await expectLater(
        repository.fetchModels(
          baseUrl: _connection.baseUrl,
          apiKey: _connection.apiKey,
        ),
        throwsA(_failure(entry.value)),
      );
      expect(client.closed, isTrue);
      expect(client.request?.followRedirects, isFalse);
    }
  });

  test('损坏编码、结构或模型ID返回响应格式错误', () async {
    for (final bytes in [
      [0xff],
      utf8.encode('{not-json'),
      utf8.encode(
        jsonEncode({
          'data': [{}],
        }),
      ),
      utf8.encode(
        jsonEncode({
          'data': [
            {'id': ' model-with-spaces '},
          ],
        }),
      ),
    ]) {
      final client = _ProbeClient((_) async => _bytesResponse(bytes));
      final repository = LocalModelConnectionRepository(
        clientFactory: () => client,
      );
      await expectLater(
        repository.fetchModels(
          baseUrl: _connection.baseUrl,
          apiKey: _connection.apiKey,
        ),
        throwsA(_failure(ModelConnectionFailureKind.invalidResponse)),
      );
      expect(client.closed, isTrue);
    }
  });

  test('声明长度和无声明的流式正文均受大小上限保护', () async {
    final limit = LocalModelConnectionRepository.maxResponseBytes;
    for (final declared in [true, false]) {
      final client = _ProbeClient(
        (_) async => http.StreamedResponse(
          Stream.value(List<int>.filled(declared ? 0 : limit + 1, 0)),
          200,
          contentLength: declared ? limit + 1 : null,
        ),
      );
      final repository = LocalModelConnectionRepository(
        clientFactory: () => client,
      );
      await expectLater(
        repository.fetchModels(
          baseUrl: _connection.baseUrl,
          apiKey: _connection.apiKey,
        ),
        throwsA(_failure(ModelConnectionFailureKind.responseTooLarge)),
      );
      expect(client.closed, isTrue);
    }
  });

  test('模型条目数量超限时不接收列表', () async {
    final client = _ProbeClient(
      (_) async => _response({
        'data': List.generate(
          LocalModelConnectionRepository.maxModelIds + 1,
          (index) => {'id': 'model-$index'},
        ),
      }),
    );
    final repository = LocalModelConnectionRepository(
      clientFactory: () => client,
    );
    await expectLater(
      repository.fetchModels(
        baseUrl: _connection.baseUrl,
        apiKey: _connection.apiKey,
      ),
      throwsA(_failure(ModelConnectionFailureKind.responseTooLarge)),
    );
    expect(client.closed, isTrue);
  });

  test('超时覆盖等待响应头及等待完整正文，并触发中止与关闭', () async {
    for (final waitingForHeaders in [true, false]) {
      final headers = Completer<http.StreamedResponse>();
      final body = waitingForHeaders ? null : StreamController<List<int>>();
      final client = _ProbeClient(
        (_) => waitingForHeaders
            ? headers.future
            : Future.value(http.StreamedResponse(body!.stream, 200)),
      );
      final repository = LocalModelConnectionRepository(
        clientFactory: () => client,
        requestTimeout: const Duration(milliseconds: 20),
      );
      await expectLater(
        repository.fetchModels(
          baseUrl: _connection.baseUrl,
          apiKey: _connection.apiKey,
        ),
        throwsA(_failure(ModelConnectionFailureKind.timeout)),
      );
      expect(client.closed, isTrue);
      final request = client.request! as http.AbortableRequest;
      expect(request.abortTrigger, isNotNull);
      await request.abortTrigger;
      if (waitingForHeaders) {
        headers.complete(_response({'data': []}));
      }
      await body?.close();
    }
  });

  test('远程明文HTTP与密钥头注入在创建客户端之前被拦截', () async {
    var clients = 0;
    final repository = LocalModelConnectionRepository(
      clientFactory: () {
        clients++;
        throw StateError('must not connect');
      },
    );
    await expectLater(
      repository.fetchModels(
        baseUrl: 'http://example.invalid/v1',
        apiKey: _connection.apiKey,
      ),
      throwsA(_failure(ModelConnectionFailureKind.insecureRemoteAddress)),
    );
    await expectLater(
      repository.fetchModels(
        baseUrl: _connection.baseUrl,
        apiKey: 'test-key\r\ninjected-header',
      ),
      throwsA(_failure(ModelConnectionFailureKind.invalidApiKey)),
    );
    expect(clients, 0);
  });
}

Matcher _configurationFailure(ModelConfigurationFailureKind kind) =>
    isA<ModelConfigurationFailure>().having(
      (failure) => failure.kind,
      'kind',
      kind,
    );

Matcher _failure(ModelConnectionFailureKind kind) =>
    isA<ModelConnectionFailure>().having(
      (failure) => failure.kind,
      'kind',
      kind,
    );

http.StreamedResponse _response(Object body, {int status = 200}) =>
    _bytesResponse(utf8.encode(jsonEncode(body)), status: status);

http.StreamedResponse _bytesResponse(List<int> bytes, {int status = 200}) =>
    http.StreamedResponse(Stream.value(bytes), status);

final class _MemorySecureStore implements SecureValueStore {
  String? value;
  String? lastKey;
  bool failRead = false;
  bool failWrite = false;
  bool discardWrites = false;
  int readAttempts = 0;
  int writeAttempts = 0;

  @override
  Future<String?> read(String key) async {
    readAttempts++;
    lastKey = key;
    if (failRead) throw StateError('private diagnostic ${_connection.apiKey}');
    return value;
  }

  @override
  Future<void> write(String key, String record) async {
    writeAttempts++;
    lastKey = key;
    if (failWrite) throw StateError('private diagnostic ${_connection.apiKey}');
    if (!discardWrites) value = record;
  }
}

final class _ProbeClient extends http.BaseClient {
  _ProbeClient(this._respond);

  final Future<http.StreamedResponse> Function(http.BaseRequest) _respond;
  http.BaseRequest? request;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest value) {
    request = value;
    return _respond(value);
  }

  @override
  void close() => closed = true;
}
