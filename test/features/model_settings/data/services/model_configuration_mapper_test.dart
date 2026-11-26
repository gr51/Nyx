// 验证加密配置第三版的参数往返、旧版只读兼容及严格结构与总量限制。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_mapper.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration_failure.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';

void main() {
  test('第三版存储完整头值和嵌套参数，解码后不可变', () {
    final configuration = ModelConfiguration(
      revision: 7,
      providers: [_provider()],
    );
    final encoded = ModelConfigurationMapper.encode(configuration);
    final document = jsonDecode(encoded) as Map<String, dynamic>;
    expect(document['version'], 5);
    final raw = (document['providers'] as List).single as Map;
    expect(raw.keys.toSet(), {
      'id',
      'name',
      'baseUrl',
      'apiKey',
      'modelIds',
      'headers',
      'extraBody',
      'protocol',
      'reasoningEffort',
      'thinkingMode',
    });
    expect(raw['headers'], {'X-Key': 'private-header', 'Authorization': ''});
    final decoded = ModelConfigurationMapper.decode(encoded);
    expect(decoded.revision, 7);
    final provider = decoded.providers.single;
    expect(provider.apiKey, 'private-key');
    expect(provider.headers.keys.toList(), ['X-Key', 'Authorization']);
    expect(provider.extraBody, {
      'top_k': 4,
      'options': [true, null],
    });
    expect(() => provider.headers.clear(), throwsUnsupportedError);
    expect(
      () => (provider.extraBody['options']! as List<Object?>).clear(),
      throwsUnsupportedError,
    );
    expect(ModelConfigurationMapper.encode(decoded), encoded);
  });

  test('第一版和第二版读取为空参数，再写统一第三版', () {
    final documents = [
      {
        'version': 1,
        'baseUrl': 'https://example.invalid/v1',
        'apiKey': 'old-key',
        'modelId': 'm',
      },
      _document(2),
    ];
    for (final document in documents) {
      final decoded = ModelConfigurationMapper.decode(jsonEncode(document));
      final provider = decoded.providers.single;
      expect(provider.headers, isEmpty);
      expect(provider.extraBody, isEmpty);
      expect(provider.apiKey, 'old-key');
      final rewritten =
          jsonDecode(ModelConfigurationMapper.encode(decoded)) as Map;
      expect(rewritten['version'], 5);
      expect((rewritten['providers'] as List).single['headers'], isEmpty);
      expect((rewritten['providers'] as List).single['extraBody'], isEmpty);
    }
  });

  test('不同版本按精确键集合读取，不接受旧版新增键或新版缺键', () {
    for (final key in ['headers', 'extraBody']) {
      final old = _document(2);
      _rawProvider(old)[key] = <String, Object?>{};
      _expectLoadFailure(old);
      final missing = _document(3);
      _rawProvider(missing).remove(key);
      _expectLoadFailure(missing);
    }
    for (final key in ['protocol', 'reasoningEffort', 'thinkingMode']) {
      final oldV4 = _document(4);
      _rawProvider(oldV4)[key] = 'openAiChat';
      _expectLoadFailure(oldV4);
      final missingV5 = _document(5);
      _rawProvider(missingV5).remove(key);
      _expectLoadFailure(missingV5);
    }
    final unknown = _document(3);
    _rawProvider(unknown)['unknown'] = null;
    _expectLoadFailure(unknown);
    _expectLoadFailure(_document(3)..['unknown'] = null);
    _expectLoadFailure(_document(6));
    _expectLoadFailure(_document(3)..['version'] = 3.0);
  });

  test('畸形或不安全参数统一为脱敏读取失败', () {
    for (final headers in <Object?>[
      null,
      [],
      {'X-Key': 1},
      {'Host': 'private-header'},
      {'X-Key': 'a', 'x-key': 'b'},
      {'X-Key': 'private-header\n'},
      {for (var i = 0; i < 17; i++) 'X-$i': ''},
    ]) {
      final document = _document(3);
      _rawProvider(document)['headers'] = headers;
      _expectLoadFailure(document);
    }
    for (final body in <Object?>[
      null,
      [],
      'private-body',
      {'model': 'override'},
      {'value': List.filled(8192, 'x').join()},
    ]) {
      final document = _document(3);
      _rawProvider(document)['extraBody'] = body;
      _expectLoadFailure(document);
    }
  });

  test('整份文档继续受 512 KiB 限制', () {
    expect(ModelConfigurationMapper.maxBytes, 512 * 1024);
    expect(
      () => ModelConfigurationMapper.decode(
        List.filled(ModelConfigurationMapper.maxBytes + 1, ' ').join(),
      ),
      throwsA(_failure(ModelConfigurationFailureKind.load)),
    );
    final configuration = ModelConfiguration(
      providers: [
        for (var i = 0; i < 32; i++)
          ModelProvider(
            id: 'p-$i',
            name: 'P',
            baseUrl: 'https://example.invalid/v1',
            apiKey: '',
            modelIds: [],
            headers: {
              for (var j = 0; j < 16; j++)
                'X-$j': List.filled(2048, 'a').join(),
            },
          ),
      ],
    );
    expect(
      () => ModelConfigurationMapper.encode(configuration),
      throwsA(_failure(ModelConfigurationFailureKind.tooLarge)),
    );
  });

  test('第四版迁移默认参数，第五版严格往返协议选项', () {
    final migrated = ModelConfigurationMapper.decode(jsonEncode(_document(4)));
    expect(migrated.providers.single.protocol, ModelProtocol.openAiChat);
    expect(migrated.providers.single.reasoningEffort, ReasoningEffort.auto);
    expect(migrated.providers.single.thinkingMode, ThinkingMode.auto);
    final oldProvider = migrated.providers.single;
    final configured = ModelConfiguration(
      providers: [
        ModelProvider(
          id: oldProvider.id,
          name: oldProvider.name,
          baseUrl: oldProvider.baseUrl,
          apiKey: oldProvider.apiKey,
          modelIds: oldProvider.modelIds,
          protocol: ModelProtocol.anthropicMessages,
          reasoningEffort: ReasoningEffort.high,
          thinkingMode: ThinkingMode.enabled,
        ),
      ],
    );
    final saved =
        jsonDecode(ModelConfigurationMapper.encode(configured)) as Map;
    expect(
      (saved['providers'] as List).single['protocol'],
      'anthropicMessages',
    );
    expect((saved['providers'] as List).single['reasoningEffort'], 'high');
    expect((saved['providers'] as List).single['thinkingMode'], 'enabled');
    final invalid = _document(5);
    _rawProvider(invalid)['protocol'] = 'notAProtocol';
    _expectLoadFailure(invalid);
  });
}

ModelProvider _provider() => ModelProvider(
  id: 'p',
  name: 'P',
  baseUrl: 'https://example.invalid/v1',
  apiKey: 'private-key',
  modelIds: ['m'],
  headers: {'X-Key': 'private-header', 'Authorization': ''},
  extraBody: {
    'top_k': 4,
    'options': [true, null],
  },
);

Map<String, Object?> _document(int version) => {
  'version': version,
  'revision': 2,
  if (version >= 4) 'contextTokens': null,
  'providers': <Map<String, Object?>>[
    {
      'id': 'p',
      'name': 'P',
      'baseUrl': 'https://example.invalid/v1',
      'apiKey': 'old-key',
      'modelIds': ['m'],
      if (version >= 3) 'headers': <String, String>{},
      if (version >= 3) 'extraBody': <String, Object?>{},
      if (version >= 5) 'protocol': 'openAiChat',
      if (version >= 5) 'reasoningEffort': 'auto',
      if (version >= 5) 'thinkingMode': 'auto',
    },
  ],
  'groups': [],
  'currentTarget': null,
};

Map<String, Object?> _rawProvider(Map<String, Object?> document) =>
    (document['providers']! as List<Map<String, Object?>>).single;

void _expectLoadFailure(Object document) {
  expect(
    () => ModelConfigurationMapper.decode(jsonEncode(document)),
    throwsA(_failure(ModelConfigurationFailureKind.load)),
  );
}

Matcher _failure(ModelConfigurationFailureKind kind) =>
    isA<ModelConfigurationFailure>()
        .having((error) => error.kind, 'kind', kind)
        .having(
          (error) => error.toString(),
          'redacted',
          'ModelConfigurationFailure(${kind.name})',
        );
