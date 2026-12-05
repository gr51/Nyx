// 覆盖配置导出不含密钥、导入不覆盖现有模型以及引用重映射。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_exchange.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_request_parameters_validation.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/services/model_configuration_import.dart';

void main() {
  test('导出及备份递归剥离 body 鉴权字段，导入也不接收这类凭据', () {
    final source = ModelConfiguration(providers: [ModelProvider(
      id: 'p', name: 'P', baseUrl: 'https://example.invalid/v1', apiKey: 'api-secret',
      modelIds: ['m'], extraBody: {
        'api_key': 'body-secret', 'options': [
          {'Authorization': 'auth-secret', 'clientSecret': 'client-secret', 'temperature': 0.5},
        ],
      },
    )]);
    for (final backup in [false, true]) {
      final encoded = backup ? ModelConfigurationExchange.encodeBackup(source)
        : ModelConfigurationExchange.encode(source);
      expect(encoded, isNot(contains('secret')));
      final root = jsonDecode(encoded) as Map<String, dynamic>;
      ((root['providers'] as List).single as Map)['extraBody'] = {'access_token': 'import-secret', 'safe': true};
      final parsed = backup ? ModelConfigurationExchange.parseBackup(utf8.encode(jsonEncode(root)))
        : ModelConfigurationExchange.parse(utf8.encode(jsonEncode(root)));
      expect(parsed.providers.single.extraBody, {'safe': true});
      expect(parsed.providers.single.apiKey, isEmpty);
    }
  });

  test('复制到名称路径和任意参数中的已知凭据拒绝导出且不回显', () {
    for (final location in ['name', 'path', 'body', 'header']) {
      final source = ModelConfiguration(providers: [ModelProvider(
        id: 'p', name: location == 'name' ? 'private-secret' : 'P',
        baseUrl: 'https://example.invalid/${location == 'path' ? 'private-secret' : 'v1'}',
        apiKey: 'private-secret', modelIds: ['m'],
        headers: location == 'header' ? {'X-private-secret': ''} : {},
        extraBody: location == 'body' ? {'options': ['private-secret']} : {},
      )]);
      for (final encode in [ModelConfigurationExchange.encode, ModelConfigurationExchange.encodeBackup]) {
        expect(() => encode(source), throwsA(isA<FormatException>()
          .having((error) => error.toString(), 'redacted', isNot(contains('private-secret')))));
      }
    }
  });

  test('私网只参与本机备份，不从便携配置导入或导出', () {
    final local = ModelConfiguration(providers: [ModelProvider(
      id: 'p', name: 'P', baseUrl: 'http://127.0.0.1:11434/v1', apiKey: '', modelIds: ['m'],
    )]);
    expect(() => ModelConfigurationExchange.encode(local), throwsA(isA<Exception>()));
    final backup = ModelConfigurationExchange.encodeBackup(local);
    expect(ModelConfigurationExchange.parseBackup(utf8.encode(backup)).providers.single.baseUrl,
      'http://127.0.0.1:11434/v1');
    final document = jsonDecode(backup) as Map<String, dynamic>;
    document['format'] = 'nyx-model-configuration';
    document.remove('currentTarget');
    expect(() => ModelConfigurationExchange.parse(utf8.encode(jsonEncode(document))),
      throwsFormatException);
  });

  test('鉴权头中的 Bearer 凭据及 URL 编码副本不能混入交换字段', () {
    for (final value in ['bearer-secret', 'api%2Fsecret']) {
      final source = ModelConfiguration(providers: [ModelProvider(
        id: 'p', name: 'P', baseUrl: 'https://example.invalid/v1', apiKey: 'api/secret',
        modelIds: ['m'], headers: {'Authorization': 'Bearer bearer-secret'},
        extraBody: {'metadata': value},
      )]);
      expect(() => ModelConfigurationExchange.encode(source), throwsFormatException);
      expect(() => ModelConfigurationExchange.encodeBackup(source), throwsFormatException);
    }
  });

  test('第二版只导出有序头名称和额外请求体，不导出任何头值', () {
    final source = ModelConfiguration(
      providers: [
        ModelProvider(
          id: 'p',
          name: 'P',
          baseUrl: 'https://example.invalid/v1',
          apiKey: 'private-api-key',
          modelIds: ['m'],
          headers: {'X-Key': 'private-header', 'authorization': 'private-auth'},
          extraBody: {
            'reasoning_effort': 'high',
            'options': [true, null],
          },
        ),
      ],
    );
    final text = ModelConfigurationExchange.encode(source);
    expect(text, isNot(contains('private')));
    final document = jsonDecode(text) as Map;
    expect(document['version'], 4);
    final raw = (document['providers'] as List).single as Map;
    expect(raw.keys.toSet(), {
      'id',
      'name',
      'baseUrl',
      'modelIds',
      'headers',
      'extraBody',
      'protocol',
      'reasoningEffort',
      'thinkingMode',
    });
    expect(raw['headers'], ['X-Key', 'authorization']);
    final decoded = ModelConfigurationExchange.parse(utf8.encode(text))
        .providers
        .single;
    expect(decoded.apiKey, isEmpty);
    expect(decoded.headers, {'X-Key': '', 'authorization': ''});
    expect(decoded.headers.keys.toList(), ['X-Key', 'authorization']);
    expect(decoded.extraBody, source.providers.single.extraBody);
  });

  test('第一版仍可读为空参数，不能在旧版中偷偷加新键', () {
    final document = _document(1);
    final provider = ModelConfigurationExchange.parse(
      utf8.encode(jsonEncode(document)),
    ).providers.single;
    expect(provider.headers, isEmpty);
    expect(provider.extraBody, isEmpty);
    for (final key in ['headers', 'extraBody']) {
      final invalid = _document(1);
      _rawProvider(invalid)[key] = [];
      expect(
        () =>
            ModelConfigurationExchange.parse(utf8.encode(jsonEncode(invalid))),
        throwsFormatException,
      );
    }
  });

  test('第三版可读为默认协议，第四版交换协议参数且不含密钥', () {
    final legacy = _document(3);
    final provider = ModelConfigurationExchange.parse(
      utf8.encode(jsonEncode(legacy)),
    ).providers.single;
    expect(provider.protocol, ModelProtocol.openAiChat);
    final configuration = ModelConfiguration(
      providers: [
        ModelProvider(
          id: 'p',
          name: 'P',
          baseUrl: 'https://example.invalid/v1',
          apiKey: 'secret',
          modelIds: ['m'],
          protocol: ModelProtocol.geminiGenerateContent,
          reasoningEffort: ReasoningEffort.max,
          thinkingMode: ThinkingMode.enabled,
        ),
      ],
    );
    final encoded = ModelConfigurationExchange.encode(configuration);
    expect(encoded, isNot(contains('secret')));
    expect(
      ModelConfigurationExchange.parse(utf8.encode(encoded))
          .providers
          .single
          .protocol,
      ModelProtocol.geminiGenerateContent,
    );
    final invalid = jsonDecode(encoded) as Map<String, Object?>;
    ((invalid['providers']! as List).single as Map)['thinkingMode'] = 'unknown';
    expect(
      () => ModelConfigurationExchange.parse(utf8.encode(jsonEncode(invalid))),
      throwsFormatException,
    );
  });

  test('第二版按精确键读取且名称列表不能携带凭据', () {
    for (final key in ['headers', 'extraBody']) {
      final missing = _document(2);
      _rawProvider(missing).remove(key);
      expect(
        () =>
            ModelConfigurationExchange.parse(utf8.encode(jsonEncode(missing))),
        throwsFormatException,
      );
    }
    for (final headers in <Object?>[
      {'X-Key': 'private-value'},
      null,
    ]) {
      final invalid = _document(2);
      _rawProvider(invalid)['headers'] = headers;
      expect(
        () =>
            ModelConfigurationExchange.parse(utf8.encode(jsonEncode(invalid))),
        throwsFormatException,
      );
    }
    final withSecret = _document(2);
    _rawProvider(withSecret)['apiKey'] = 'private-key';
    expect(
      () =>
          ModelConfigurationExchange.parse(utf8.encode(jsonEncode(withSecret))),
      throwsFormatException,
    );
  });

  test('导入也复用领域的头和请求体校验', () {
    for (final entry in <(String, Object?, ModelRequestParametersFailureKind)>[
      (
        'headers',
        ['X-Key', 'X-Key'],
        ModelRequestParametersFailureKind.duplicateHeaderName,
      ),
      (
        'headers',
        ['X-Key', 'x-key'],
        ModelRequestParametersFailureKind.duplicateHeaderName,
      ),
      (
        'headers',
        List.generate(17, (index) => 'X-$index'),
        ModelRequestParametersFailureKind.tooManyHeaders,
      ),
      ('headers', ['Host'], ModelRequestParametersFailureKind.protectedHeader),
      (
        'headers',
        ['X Key'],
        ModelRequestParametersFailureKind.invalidHeaderName,
      ),
      ('headers', [''], ModelRequestParametersFailureKind.invalidHeaderName),
      ('headers', [null], ModelRequestParametersFailureKind.invalidHeaderName),
      (
        'headers',
        [List.filled(65, 'x').join()],
        ModelRequestParametersFailureKind.invalidHeaderName,
      ),
      ('extraBody', [], ModelRequestParametersFailureKind.extraBodyNotObject),
      ('extraBody', null, ModelRequestParametersFailureKind.extraBodyNotObject),
      (
        'extraBody',
        {'stream': false},
        ModelRequestParametersFailureKind.extraBodyProtectedKey,
      ),
      (
        'extraBody',
        {'x': List.filled(8192, 'x').join()},
        ModelRequestParametersFailureKind.extraBodyTooLarge,
      ),
    ]) {
      final document = _document(2);
      _rawProvider(document)[entry.$1] = entry.$2;
      expect(
        () =>
            ModelConfigurationExchange.parse(utf8.encode(jsonEncode(document))),
        throwsA(
          isA<ModelRequestParametersFailure>().having(
            (error) => error.kind,
            'kind',
            entry.$3,
          ),
        ),
      );
    }
  });

  test('畸形交换文档的解码异常不回显请求参数', () {
    expect(
      () => ModelConfigurationExchange.parse(
        utf8.encode('{"private-body":invalid}'),
      ),
      throwsA(
        isA<FormatException>()
            .having((error) => error.source, 'source', isNull)
            .having(
              (error) => error.toString(),
              'redacted',
              isNot(contains('private-body')),
            ),
      ),
    );
  });

  test(
    'roundtrip omits secrets and import appends fresh provider/group ids',
    () {
      final source = ModelConfiguration(
        providers: [
          ModelProvider(
            id: 'provider-one',
            name: 'A',
            baseUrl: 'https://api.example/v1',
            apiKey: 'secret',
            modelIds: ['model-a'],
          ),
        ],
        groups: [
          ModelRoutingGroup(
            id: 'group-one',
            name: 'G',
            members: [
              const ModelReference(
                providerId: 'provider-one',
                modelId: 'model-a',
              ),
            ],
            strategy: ModelRoutingStrategy.ordered,
          ),
        ],
      );
      final text = ModelConfigurationExchange.encode(source);
      expect(text, isNot(contains('secret')));
      final imported = ModelConfigurationExchange.parse(utf8.encode(text));
      expect(imported.providers.single.apiKey, isEmpty);
      final current = ModelConfiguration(
        providers: [
          ModelProvider(
            id: 'existing',
            name: 'Existing',
            baseUrl: 'https://other.example/v1',
            apiKey: 'keep',
            modelIds: ['m'],
          ),
        ],
      );
      final appended = appendModelConfiguration(current, imported);
      expect(appended.providers, hasLength(2));
      expect(appended.providers.first.apiKey, 'keep');
      expect(appended.providers.last.id, isNot(imported.providers.single.id));
      expect(
        appended.groups.single.members.single.providerId,
        appended.providers.last.id,
      );
      expect(
        appended.currentTarget,
        const DirectModelTarget(
          ModelReference(providerId: 'existing', modelId: 'm'),
        ),
      );
    },
  );
  test('rejects auth URL and unknown credential field', () {
    expect(
      () => ModelConfigurationExchange.parse(
        utf8.encode(
          jsonEncode({
            'format': 'nyx-model-configuration',
            'version': 1,
            'providers': [
              {
                'id': 'x',
                'name': 'X',
                'baseUrl': 'https://user@api.example',
                'apiKey': 'bad',
                'modelIds': ['m'],
              },
            ],
            'groups': [],
          }),
        ),
      ),
      throwsFormatException,
    );
  });
}

Map<String, Object?> _document(int version) => {
  'format': 'nyx-model-configuration',
  'version': version,
  if (version >= 3) 'contextTokens': null,
  'providers': <Map<String, Object?>>[
    {
      'id': 'p',
      'name': 'P',
      'baseUrl': 'https://example.invalid/v1',
      'modelIds': ['m'],
      if (version >= 2) 'headers': <String>[],
      if (version >= 2) 'extraBody': <String, Object?>{},
      if (version >= 4) 'protocol': 'openAiChat',
      if (version >= 4) 'reasoningEffort': 'auto',
      if (version >= 4) 'thinkingMode': 'auto',
    },
  ],
  'groups': [],
};

Map<String, Object?> _rawProvider(Map<String, Object?> document) =>
    (document['providers']! as List<Map<String, Object?>>).single;
