// 验证无凭据模型备份保留身份、严格拒绝密钥字段并经串行存储提交和回滚。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/model_settings/data/services/model_backup_participant.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_exchange.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_store.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/models/model_request_parameters_validation.dart';

import '../../../../support/model_backup_fixture.dart';

void main() {
  test('restore and rollback preserve native protocols and context budgets', () async {
    final store = ModelConfigurationStore(BackupMemorySecureStore());
    final local = ModelConfiguration(providers: [ModelProvider(
      id: 'p', name: 'P', baseUrl: 'https://example.invalid/v1',
      apiKey: 'local-secret', modelIds: ['m'],
    )], contextTokens: 8192);
    await store.commit(local, expectedRevision: 0);
    for (final protocol in ModelProtocol.values) {
      final replacement = ModelConfiguration(providers: [ModelProvider(
        id: 'p', name: 'P', baseUrl: 'https://example.invalid/v1',
        apiKey: '', modelIds: ['m'], protocol: protocol,
        reasoningEffort: ReasoningEffort.high, thinkingMode: ThinkingMode.enabled,
      )], contextTokens: 32768);
      final parsed = ModelConfigurationExchange.parseBackup(utf8.encode(
        ModelConfigurationExchange.encodeBackup(replacement),
      ));
      final commit = await ModelBackupParticipant(store).replaceConfiguration(parsed);
      final saved = await store.load();
      expect(saved.contextTokens, 32768);
      expect(saved.providers.single.protocol, protocol);
      expect(saved.providers.single.reasoningEffort, ReasoningEffort.high);
      expect(saved.providers.single.thinkingMode, ThinkingMode.enabled);
      expect(saved.providers.single.apiKey, 'local-secret');
      await commit.rollback();
      final rolledBack = await store.load();
      expect(rolledBack.contextTokens, 8192);
      expect(rolledBack.providers.single.protocol, ModelProtocol.openAiChat);
      expect(rolledBack.providers.single.apiKey, 'local-secret');
    }
  });

  test('backup keeps provider/group/target IDs and never encodes credentials', () {
    final configuration = backupConfiguration(
      headers: {'X-Private-Header': 'header-secret'},
      extraBody: {'reasoning_effort': 'high', 'options': [true, null]},
    );
    final encoded = ModelConfigurationExchange.encodeBackup(configuration);
    expect(encoded, isNot(contains('synthetic-secret')));
    expect(encoded, isNot(contains('header-secret')));
    expect(encoded, isNot(contains('apiKey')));
    final decoded = ModelConfigurationExchange.parseBackup(utf8.encode(encoded));
    expect(decoded.providers.single.id, 'provider-one');
    expect(decoded.providers.single.apiKey, isEmpty);
    expect(decoded.providers.single.headers, {'X-Private-Header': ''});
    expect(decoded.providers.single.extraBody, configuration.providers.single.extraBody);
    expect(decoded.groups.single.id, 'group-one');
    expect(decoded.currentTarget, configuration.currentTarget);
    final exchange = ModelConfigurationExchange.parse(utf8.encode(ModelConfigurationExchange.encode(configuration)));
    expect(exchange.providers.single.id, isNot('provider-one'));
    expect(exchange.groups.single.id, isNot('group-one'));
    final raw = jsonDecode(encoded) as Map<String, dynamic>;
    (raw['providers'] as List).single['apiKey'] = 'forbidden';
    expect(() => ModelConfigurationExchange.parseBackup(utf8.encode(jsonEncode(raw))), throwsFormatException);
  });

  test('backup rejects header value objects without echoing their secret content', () {
    final encoded = ModelConfigurationExchange.encodeBackup(
      backupConfiguration(headers: {'X-Private-Header': 'header-secret-value'}),
    );
    expect(encoded, isNot(contains('header-secret-value')));
    final raw = jsonDecode(encoded) as Map<String, dynamic>;
    (raw['providers'] as List).single['headers'] = {
      'X-Private-Header': 'injected-header-secret',
    };
    final error = expectFormatException(
      () => ModelConfigurationExchange.parseBackup(utf8.encode(jsonEncode(raw))),
    );
    expect(error.toString(), isNot(contains('injected-header-secret')));
    expect(error.toString(), isNot(contains('X-Private-Header')));
  });

  test('backup validates body fields and matches local header secrets case-insensitively', () {
    final encoded = ModelConfigurationExchange.encodeBackup(
      backupConfiguration(
        key: '',
        headers: {'X-Private-Header': ''},
        extraBody: {'reasoning_effort': 'high'},
      ),
    );
    final raw = jsonDecode(encoded) as Map<String, dynamic>;
    (raw['providers'] as List).single['extraBody'] = {
      'stream': 'injected-body-secret',
    };
    expect(
      () => ModelConfigurationExchange.parseBackup(utf8.encode(jsonEncode(raw))),
      throwsA(
        isA<ModelRequestParametersFailure>().having(
          (error) => error.kind,
          'kind',
          ModelRequestParametersFailureKind.extraBodyProtectedKey,
        ),
      ),
    );

    final backup = ModelConfigurationExchange.parseBackup(
      utf8.encode(encoded),
    );
    final local = backupConfiguration(
      headers: {'x-private-header': 'local-header-secret'},
    );
    final retained = ModelBackupParticipant.retainCredentials(backup, local);
    expect(retained.providers.single.headers, {
      'X-Private-Header': 'local-header-secret',
    });
    expect(retained.providers.single.extraBody, {'reasoning_effort': 'high'});
  });

  test('API key and matching header secrets require matching ID and normalized endpoint', () {
    final backup = backupConfiguration(
      key: '',
      headers: {'X-Local-Secret': '', 'X-New-Header': ''},
      extraBody: {'reasoning_effort': 'low'},
    );
    final local = backupConfiguration(
      headers: {
        'X-Local-Secret': 'local-header-secret',
        'X-Removed-Header': 'removed-secret',
      },
    );
    final retained = ModelBackupParticipant.retainCredentials(backup, local).providers.single;
    expect(retained.apiKey, 'synthetic-secret');
    expect(retained.headers, {
      'X-Local-Secret': 'local-header-secret',
      'X-New-Header': '',
    });
    expect(retained.extraBody, {'reasoning_effort': 'low'});

    final normalizedLocal = backupConfiguration(
      baseUrl: 'https://EXAMPLE.invalid/v1/',
      headers: {'X-Local-Secret': 'normalized-endpoint-secret'},
    );
    final normalizedRetained =
        ModelBackupParticipant.retainCredentials(backup, normalizedLocal).providers.single;
    expect(normalizedRetained.apiKey, 'synthetic-secret');
    expect(normalizedRetained.headers['X-Local-Secret'], 'normalized-endpoint-secret');

    final otherEndpoint = ModelBackupParticipant.retainCredentials(
      backup,
      backupConfiguration(
        baseUrl: 'https://other.invalid/v1',
        headers: {'X-Local-Secret': 'must-not-cross-endpoint'},
      ),
    ).providers.single;
    expect(otherEndpoint.apiKey, isEmpty);
    expect(otherEndpoint.headers.values, everyElement(isEmpty));

    final otherId = ModelConfiguration(
      providers: [
        ModelProvider(
          id: 'another-provider',
          name: '合成供应商',
          baseUrl: 'https://example.invalid/v1',
          apiKey: 'different-id-secret',
          modelIds: const ['model-a'],
          headers: {'X-Local-Secret': 'different-id-header-secret'},
        ),
      ],
    );
    final idMismatch = ModelBackupParticipant.retainCredentials(backup, otherId).providers.single;
    expect(idMismatch.apiKey, isEmpty);
    expect(idMismatch.headers.values, everyElement(isEmpty));
  });

  test('successful replacement and uncertain acknowledgement both support rollback', () async {
    final secure = BackupMemorySecureStore();
    final store = ModelConfigurationStore(secure);
    await store.commit(backupConfiguration(), expectedRevision: 0);
    final participant = ModelBackupParticipant(store);
    final replacement = backupConfiguration(key: '', baseUrl: 'https://restored.invalid/v1');
    final commit = await participant.replaceConfiguration(replacement);
    expect((await store.load()).providers.single.apiKey, isEmpty);
    await commit.rollback();
    expect((await store.load()).providers.single.apiKey, 'synthetic-secret');
    secure.failAfterNextWrite = true;
    await expectLater(participant.replaceConfiguration(replacement), throwsA(isA<Exception>()));
    expect((await store.load()).providers.single.apiKey, 'synthetic-secret');
    expect((await store.load()).providers.single.baseUrl, 'https://example.invalid/v1');
  });

  test('snapshot and staged document use the same credential-free format', () async {
    final root = await Directory.systemTemp.createTemp('nyx-model-backup-');
    try {
      final store = ModelConfigurationStore(BackupMemorySecureStore());
      await store.commit(backupConfiguration(), expectedRevision: 0);
      final participant = ModelBackupParticipant(store);
      await participant.collect(root);
      final staged = await ModelBackupParticipant.readStage(root);
      expect(staged.providers.single.apiKey, isEmpty);
      expect(staged.groups.single.id, 'group-one');
      await File('${root.path}/unknown.json').writeAsString('{}');
      await expectLater(ModelBackupParticipant.readStage(root), throwsFormatException);
    } finally {
      await root.delete(recursive: true);
    }
  });

  test('bounded model fields retain the backup limit failure category', () async {
    final root = await Directory.systemTemp.createTemp('nyx-model-limit-');
    try {
      final raw = jsonDecode(ModelConfigurationExchange.encodeBackup(backupConfiguration())) as Map<String, dynamic>;
      (raw['providers'] as List).single['name'] = 'x' * 81;
      final bytes = utf8.encode(jsonEncode(raw));
      expect(() => ModelConfigurationExchange.parseBackup(bytes), throwsA(isA<ModelConfigurationExchangeLimit>()));
      await File('${root.path}/${ModelBackupParticipant.fileName}').writeAsBytes(bytes);
      await expectLater(ModelBackupParticipant.readStage(root), throwsA(
        isA<BackupFailure>().having((failure) => failure.kind, 'kind', BackupFailureKind.limitExceeded),
      ));
    } finally {
      await root.delete(recursive: true);
    }
  });
}

FormatException expectFormatException(void Function() action) {
  try {
    action();
  } on FormatException catch (error) {
    return error;
  }
  throw StateError('Expected a format failure');
}
