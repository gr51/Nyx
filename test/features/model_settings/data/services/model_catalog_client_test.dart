// 验证模型目录自定义鉴权头、空值头省略、无请求体、发送前校验及异常脱敏。
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nyx/features/model_settings/data/services/model_catalog_client.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_failure.dart';
import 'package:nyx/features/model_settings/domain/models/model_request_parameters_validation.dart';

void main() {
  test('目录拒绝凭据回显与重复字段，不能把凭据发布为模型名称', () async {
    for (final body in [
      '{"data":[{"id":"private-key"}]}',
      '{"data":[{"id":"model/private-header"}]}',
      '{"data":[{"id":"model/bearer-secret"}]}',
      '{"data":[],"data":[{"id":"m"}]}',
      '{"data":[{"id":"private-key","id":"m"}]}',
    ]) {
      final client = _ProbeClient()..body = body;
      await expectLater(ModelCatalogClient(clientFactory: () => client).fetch(
        baseUrl: 'https://example.invalid/v1', apiKey: 'private-key',
        headers: {'X-Key': 'private-header', 'Authorization': 'Bearer bearer-secret'},
      ), throwsA(isA<ModelConnectionFailure>()
        .having((error) => error.kind, 'kind', ModelConnectionFailureKind.invalidResponse)
        .having((error) => error.toString(), 'redacted', isNot(contains('private')))));
      expect(client.closed, isTrue);
    }
  });

  test('目录 GET 覆盖默认 Bearer 且不携带请求体', () async {
    for (final name in ['Authorization', 'authorization', 'AUTHORIZATION']) {
      final client = _ProbeClient();
      final catalog = ModelCatalogClient(clientFactory: () => client);
      expect(await catalog.fetch(
        baseUrl: 'https://example.invalid/v1', apiKey: 'default-secret',
        headers: {name: 'custom-secret', 'X-Key': 'private-header'},
      ), ['m']);
      final request = client.request! as http.Request;
      expect(request.method, 'GET');
      expect(request.headers['authorization'], 'custom-secret');
      expect(request.headers.keys.where((key) => key.toLowerCase() == 'authorization'), hasLength(1));
      expect(request.headers['X-Key'], 'private-header');
      expect(request.headers['Accept'], 'application/json');
      expect(request.bodyBytes, isEmpty);
      expect(client.closed, isTrue);
    }
  });

  test('空值自定义头不发送，空 authorization 不取代默认 Bearer', () async {
    for (final key in ['', 'default-secret']) {
      final client = _ProbeClient();
      await ModelCatalogClient(clientFactory: () => client).fetch(
        baseUrl: 'https://example.invalid/v1', apiKey: key,
        headers: {
          'Authorization': '',
          'X-Empty': '',
          'X-Key': 'private-header',
        },
      );
      expect(
        client.request!.headers['Authorization'],
        key.isEmpty ? isNull : 'Bearer $key',
      );
      expect(client.request!.headers.containsKey('X-Empty'), isFalse);
      expect(client.request!.headers['X-Key'], 'private-header');
    }
  });

  test('非法自定义头在创建客户端之前返回脱敏分类', () async {
    var creations = 0;
    final catalog = ModelCatalogClient(clientFactory: () {
      creations++;
      throw StateError('must not connect');
    });
    for (final entry in <(Map<String, String>, ModelRequestParametersFailureKind)>[
      ({'Accept': 'private-header'}, ModelRequestParametersFailureKind.protectedHeader),
      ({'X-Key': 'private-header\r\n'}, ModelRequestParametersFailureKind.invalidHeaderValue),
      ({'X-Key': 'a', 'x-key': 'b'}, ModelRequestParametersFailureKind.duplicateHeaderName),
    ]) {
      await expectLater(catalog.fetch(
        baseUrl: 'https://example.invalid/v1', apiKey: '', headers: entry.$1,
      ), throwsA(isA<ModelRequestParametersFailure>()
          .having((error) => error.kind, 'kind', entry.$2)
          .having((error) => error.toString(), 'redacted', isNot(contains('private')))));
    }
    expect(creations, 0);
  });

  test('底层异常不携带自定义头内容', () async {
    final client = _ProbeClient()..fail = true;
    await expectLater(ModelCatalogClient(clientFactory: () => client).fetch(
      baseUrl: 'https://example.invalid/v1', apiKey: '', headers: {'X-Key': 'private-header'},
    ), throwsA(isA<ModelConnectionFailure>()
        .having((error) => error.kind, 'kind', ModelConnectionFailureKind.request)
        .having((error) => error.toString(), 'redacted', 'ModelConnectionFailure(request)')));
    expect(client.closed, isTrue);
  });

  test('客户端清理异常不泄露凭据或覆盖目录结果与失败分类', () async {
    for (final failRequest in [false, true]) {
      final client = _ProbeClient()
        ..fail = failRequest
        ..failClose = true;
      final result = ModelCatalogClient(clientFactory: () => client).fetch(
        baseUrl: 'https://example.invalid/v1', apiKey: '',
        headers: {'X-Key': 'private-header'},
      );
      if (failRequest) {
        await expectLater(result, throwsA(isA<ModelConnectionFailure>()
            .having((error) => error.kind, 'kind', ModelConnectionFailureKind.request)
            .having((error) => error.toString(), 'redacted', 'ModelConnectionFailure(request)')));
      } else {
        expect(await result, ['m']);
      }
      expect(client.closed, isTrue);
    }
  });
}

final class _ProbeClient extends http.BaseClient {
  http.BaseRequest? request;
  bool closed = false;
  bool fail = false;
  bool failClose = false;
  String body = '{"data":[{"id":"m"}]}';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest value) async {
    request = value;
    if (fail) {
      throw StateError('private-header');
    }
    return http.StreamedResponse(Stream.value(body.codeUnits), 200);
  }

  @override
  void close() {
    closed = true;
    if (failClose) {
      throw StateError('private-header');
    }
  }
}
