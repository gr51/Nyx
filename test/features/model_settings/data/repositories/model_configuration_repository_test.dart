// 验证多供应商配置迁移、加密整体提交、并发版本与失败恢复边界。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/secure_value_store.dart';
import 'package:nyx/features/model_settings/data/repositories/local_model_connection_repository.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_mapper.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration_failure.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';

ModelProvider _provider(
  String id, {
  List<String> models = const ['model-a'],
  String? key,
}) => ModelProvider(
  id: id,
  name: id,
  baseUrl: 'https://example.invalid/$id/v1',
  apiKey: key ?? 'synthetic-$id',
  modelIds: models,
);
ModelReference _ref(String provider, [String model = 'model-a']) =>
    ModelReference(providerId: provider, modelId: model);
Matcher _failure(ModelConfigurationFailureKind kind) =>
    isA<ModelConfigurationFailure>().having((e) => e.kind, 'kind', kind);

void main() {
  test('第三版完整保存并重开自定义头凭据和请求体参数', () async {
    final store = _Store();
    final repository = LocalModelConnectionRepository(secureStore: store);
    final provider = ModelProvider(
      id: 'gateway',
      name: '网关',
      baseUrl: 'https://example.invalid/v1',
      apiKey: 'private-api-key',
      modelIds: ['model-a'],
      headers: {'Authorization': 'private-header', 'X-Empty': ''},
      extraBody: {
        'top_k': 9,
        'options': [true, null],
      },
    );
    final saved = await repository.commitConfiguration(
      ModelConfiguration(providers: [provider]),
      expectedRevision: 0,
    );
    final document = jsonDecode(store.value!) as Map<String, dynamic>;
    expect(document['version'], 5);
    expect((document['providers'] as List).single['headers'], provider.headers);
    final loaded = await LocalModelConnectionRepository(secureStore: store)
        .loadConfiguration();
    expect(loaded.revision, saved.revision);
    expect(loaded.providers.single.apiKey, provider.apiKey);
    expect(loaded.providers.single.headers, provider.headers);
    expect(loaded.providers.single.extraBody, provider.extraBody);
    expect(store.writes, 1);
    expect(loaded.providers.single.toString(), 'ModelProvider(<redacted>)');
  });

  test('旧配置只读映射当前模型，首次显式修改才迁移v3且不请求网络', () async {
    final store = _Store()
      ..value = jsonEncode({
        'version': 1,
        'baseUrl': 'https://example.invalid/custom/v1',
        'apiKey': 'synthetic-legacy',
        'modelId': 'group/remote',
      });
    final raw = store.value;
    final repo = LocalModelConnectionRepository(
      secureStore: store,
      clientFactory: () => throw StateError('unexpected network'),
    );
    final old = await repo.loadConfiguration();
    expect(store.writes, 0);
    expect(store.value, raw);
    expect(old.providers.single.apiKey, 'synthetic-legacy');
    expect(
      old.currentTarget,
      DirectModelTarget(_ref('provider-legacy', 'group/remote')),
    );
    expect(
      (await repo.loadConfiguration()).providers.single.id,
      old.providers.single.id,
    );
    final next = await repo.commitConfiguration(
      old.putProvider(_provider('provider-b')),
      expectedRevision: 0,
    );
    expect(next.revision, 1);
    expect((jsonDecode(store.value!) as Map)['version'], 5);
    expect(next.providers, hasLength(2));
    final reopened = await LocalModelConnectionRepository(secureStore: store)
        .loadConfiguration();
    expect(reopened.providers.map((p) => p.apiKey), [
      'synthetic-legacy',
      'synthetic-provider-b',
    ]);
    expect(reopened.currentTarget, old.currentTarget);
  });

  test('多模型与本地组整体保存，远端group标识保持为实际模型', () async {
    final store = _Store();
    final repo = LocalModelConnectionRepository(secureStore: store);
    var config = ModelConfiguration(
      providers: [
        _provider('a', models: ['model-a', 'group/remote']),
        _provider('b'),
      ],
    );
    config = config
        .putGroup(
          ModelRoutingGroup(
            id: 'daily',
            name: '日常',
            members: [_ref('a'), _ref('b')],
            strategy: ModelRoutingStrategy.ordered,
            maxAttempts: 2,
          ),
        )
        .select(const RoutingModelTarget('daily'));
    final saved = await repo.commitConfiguration(config, expectedRevision: 0);
    final loaded = await repo.loadConfiguration();
    expect(loaded.label(loaded.currentTarget), '日常');
    expect(loaded.group('daily')!.members, [_ref('a'), _ref('b')]);
    expect(
      loaded.connection(_ref('a', 'group/remote'))!.modelId,
      'group/remote',
    );
    expect(loaded.revision, saved.revision);
    expect(loaded.toString(), isNot(contains('synthetic-')));
    expect(loaded.providers.first.toString(), isNot(contains('synthetic-')));
  });

  test('损坏与未知版本不伪装空库，也不能被提交覆盖', () async {
    for (final raw in [
      'broken',
      '{"version":9}',
      '{"version":2,"revision":0}',
      jsonEncode({
        'version': 1.0,
        'baseUrl': 'https://example.invalid',
        'apiKey': '',
        'modelId': 'a',
      }),
      'x' * (ModelConfigurationMapper.maxBytes + 1),
    ]) {
      final store = _Store()..value = raw;
      final repo = LocalModelConnectionRepository(secureStore: store);
      await expectLater(
        repo.loadConfiguration(),
        throwsA(_failure(ModelConfigurationFailureKind.load)),
      );
      await expectLater(
        repo.commitConfiguration(ModelConfiguration(), expectedRevision: 0),
        throwsA(_failure(ModelConfigurationFailureKind.load)),
      );
      expect(store.value, raw);
      expect(store.writes, 0);
    }
  });

  test('同存储的两仓库串行重读版本，过期提交不能丢失第一项', () async {
    final store = _Store()..writeBarrier = Completer<void>();
    final a = LocalModelConnectionRepository(secureStore: store);
    final b = LocalModelConnectionRepository(secureStore: store);
    final first = a.commitConfiguration(
      ModelConfiguration(providers: [_provider('a')]),
      expectedRevision: 0,
    );
    await store.writeStarted.future;
    final second = b.commitConfiguration(
      ModelConfiguration(providers: [_provider('b')]),
      expectedRevision: 0,
    );
    final rejected = expectLater(
      second,
      throwsA(_failure(ModelConfigurationFailureKind.conflict)),
    );
    store.writeBarrier!.complete();
    await first;
    await rejected;
    expect((await b.loadConfiguration()).providers.map((p) => p.id), ['a']);
    expect(store.writes, 1);
  });

  test('读取等待在途提交的回读完成而非观察中间未确认值', () async {
    final store = _Store()..writeBarrier = Completer<void>();
    final repo = LocalModelConnectionRepository(secureStore: store);
    final pending = repo.commitConfiguration(
      ModelConfiguration(providers: [_provider('a')]),
      expectedRevision: 0,
    );
    await store.writeStarted.future;
    var readDone = false;
    final read = repo.loadConfiguration().then((v) {
      readDone = true;
      return v;
    });
    await Future<void>.delayed(Duration.zero);
    expect(readDone, isFalse);
    store.writeBarrier!.complete();
    await pending;
    expect((await read).providers.single.id, 'a');
  });

  test('写失败不堵后续提交且不修改既有配置', () async {
    final store = _Store();
    final repo = LocalModelConnectionRepository(secureStore: store);
    final first = await repo.commitConfiguration(
      ModelConfiguration(providers: [_provider('a')]),
      expectedRevision: 0,
    );
    store.failWrite = true;
    await expectLater(
      repo.commitConfiguration(
        first.putProvider(_provider('b')),
        expectedRevision: 1,
      ),
      throwsA(_failure(ModelConfigurationFailureKind.save)),
    );
    expect((await repo.loadConfiguration()).providers, hasLength(1));
    store.failWrite = false;
    final saved = await repo.commitConfiguration(
      first.putProvider(_provider('b')),
      expectedRevision: 1,
    );
    expect(saved.providers, hasLength(2));
  });

  test('平台已写入但回读失败后相同草稿重试幂等，不重复新增', () async {
    final store = _Store()..failReadBackOnce = true;
    final repo = LocalModelConnectionRepository(secureStore: store);
    final draft = ModelConfiguration(providers: [_provider('a')]);
    await expectLater(
      repo.commitConfiguration(draft, expectedRevision: 0),
      throwsA(_failure(ModelConfigurationFailureKind.save)),
    );
    expect(store.value, isNotNull);
    final recovered = await repo.commitConfiguration(
      draft,
      expectedRevision: 0,
    );
    expect(recovered.providers, hasLength(1));
    expect(recovered.revision, 1);
    expect(store.writes, 1);
  });

  test('路由版本由仓库更新后的不确定回读重试也保持幂等', () async {
    final store = _Store();
    final repo = LocalModelConnectionRepository(secureStore: store);
    final first = await repo.commitConfiguration(
      ModelConfiguration(
        providers: [_provider('a'), _provider('b')],
        groups: [
          ModelRoutingGroup(
            id: 'daily',
            name: '日常',
            members: [_ref('a'), _ref('b')],
            picked: _ref('a'),
          ),
        ],
      ),
      expectedRevision: 0,
    );
    final draft = ModelConfiguration(
      revision: first.revision,
      providers: first.providers,
      groups: [
        ModelRoutingGroup(
          id: 'daily',
          name: '日常',
          members: [_ref('a'), _ref('b')],
          picked: _ref('b'),
        ),
      ],
    );
    store.failReadBackOnce = true;
    store.resetReadBack();
    await expectLater(
      repo.commitConfiguration(draft, expectedRevision: 1),
      throwsA(_failure(ModelConfigurationFailureKind.save)),
    );
    final recovered = await repo.commitConfiguration(
      draft,
      expectedRevision: 1,
    );
    expect(recovered.groups.single.version, 2);
    expect(recovered.groups.single.picked, _ref('b'));
    expect(recovered.revision, 2);
    expect(store.writes, 2);
  });

  test('不同过期草稿不被不确定写入恢复逻辑自动合并', () async {
    final store = _Store()..failReadBackOnce = true;
    final repo = LocalModelConnectionRepository(secureStore: store);
    await expectLater(
      repo.commitConfiguration(
        ModelConfiguration(providers: [_provider('a')]),
        expectedRevision: 0,
      ),
      throwsA(_failure(ModelConfigurationFailureKind.save)),
    );
    await expectLater(
      repo.commitConfiguration(
        ModelConfiguration(providers: [_provider('b')]),
        expectedRevision: 0,
      ),
      throwsA(_failure(ModelConfigurationFailureKind.conflict)),
    );
    expect((await repo.loadConfiguration()).providers.single.id, 'a');
  });

  test('组定义版本由仓库维护，名称变化不重置，成员和手动选择变化递增', () async {
    final repo = LocalModelConnectionRepository(secureStore: _Store());
    final a = _ref('a'), b = _ref('b');
    var value = await repo.commitConfiguration(
      ModelConfiguration(
        providers: [_provider('a'), _provider('b')],
        groups: [
          ModelRoutingGroup(
            id: 'daily',
            name: '日常',
            members: [a, b],
            picked: a,
            version: 999,
          ),
        ],
      ),
      expectedRevision: 0,
    );
    expect(value.groups.single.version, 1);
    value = await repo.commitConfiguration(
      value.putGroup(
        ModelRoutingGroup(id: 'daily', name: '改名', members: [a, b], picked: a),
      ),
      expectedRevision: value.revision,
    );
    expect(value.groups.single.version, 1);
    value = await repo.commitConfiguration(
      value.putGroup(
        ModelRoutingGroup(id: 'daily', name: '改名', members: [a, b], picked: b),
      ),
      expectedRevision: value.revision,
    );
    expect(value.groups.single.version, 2);
    value = await repo.commitConfiguration(
      value.putGroup(
        ModelRoutingGroup(id: 'daily', name: '改名', members: [b, a], picked: b),
      ),
      expectedRevision: value.revision,
    );
    expect(value.groups.single.version, 3);
  });

  test('引用保护与清除当前目标在一个提交内，删最后一项不会复活旧值', () async {
    final store = _Store();
    final repo = LocalModelConnectionRepository(secureStore: store);
    final initial = ModelConfiguration(
      providers: [_provider('a')],
      groups: [
        ModelRoutingGroup(
          id: 'daily',
          name: '日常',
          members: [_ref('a')],
          picked: _ref('a'),
        ),
      ],
      currentTarget: const RoutingModelTarget('daily'),
    );
    final first = await repo.commitConfiguration(initial, expectedRevision: 0);
    await expectLater(
      repo.commitConfiguration(first.removeProvider('a'), expectedRevision: 1),
      throwsA(_failure(ModelConfigurationFailureKind.referenced)),
    );
    await expectLater(
      repo.commitConfiguration(first.removeGroup('daily'), expectedRevision: 1),
      throwsA(_failure(ModelConfigurationFailureKind.referenced)),
    );
    final empty = await repo.commitConfiguration(
      ModelConfiguration(),
      expectedRevision: 1,
    );
    expect(empty.revision, 2);
    expect((await repo.loadConfiguration()).providers, isEmpty);
    expect((await repo.loadConfiguration()).currentTarget, isNull);
    expect((jsonDecode(store.value!) as Map)['version'], 5);
  });

  test('非法名称、重复身份、当前引用、成员、策略和总大小拒绝写入', () async {
    final ref = _ref('a');
    final provider = _provider('a');
    for (final value in [
      ModelConfiguration(providers: [provider, provider]),
      ModelConfiguration(
        providers: [
          _provider('a', models: ['same', 'same']),
        ],
      ),
      ModelConfiguration(
        providers: [provider],
        currentTarget: DirectModelTarget(_ref('missing')),
      ),
      ModelConfiguration(
        providers: [provider],
        groups: [ModelRoutingGroup(id: 'g', name: 'group', members: [])],
      ),
      ModelConfiguration(
        providers: [provider],
        groups: [
          ModelRoutingGroup(id: 'g', name: 'group', members: [ref]),
        ],
      ),
      ModelConfiguration(
        providers: [provider],
        groups: [
          ModelRoutingGroup(
            id: 'g',
            name: 'group',
            members: [ref, ref],
            picked: ref,
          ),
        ],
      ),
      ModelConfiguration(
        providers: [provider],
        groups: [
          ModelRoutingGroup(
            id: 'g',
            name: 'group',
            members: [ref],
            picked: ref,
            maxAttempts: 2,
          ),
        ],
      ),
      ModelConfiguration(
        providers: [
          ModelProvider(
            id: 'a',
            name: 'bad\nname',
            baseUrl: provider.baseUrl,
            apiKey: '',
            modelIds: [],
          ),
        ],
      ),
      ModelConfiguration(
        providers: List.generate(33, (i) => _provider('p-$i')),
      ),
      ModelConfiguration(
        providers: List.generate(
          8,
          (i) => _provider(
            'p-$i',
            models: List.generate(512, (n) => 'model-$n-${'x' * 240}'),
          ),
        ),
      ),
    ]) {
      final store = _Store();
      final repo = LocalModelConnectionRepository(secureStore: store);
      await expectLater(
        repo.commitConfiguration(value, expectedRevision: 0),
        throwsA(isA<ModelConfigurationFailure>()),
      );
      expect(store.writes, 0);
    }
  });

  test('读取拒绝重复字段身份和未知字段而非默默丢数据', () async {
    final valid = jsonDecode(
      ModelConfigurationMapper.encode(
        ModelConfiguration(providers: [_provider('a')]),
      ),
    ) as Map<String, dynamic>;
    for (final record in [
      {...valid, 'unknown': true},
      {
        ...valid,
        'providers': [valid['providers'][0], valid['providers'][0]],
      },
      {
        ...valid,
        'currentTarget': {'kind': 'other', 'groupId': 'g'},
      },
    ]) {
      expect(
        () => ModelConfigurationMapper.decode(jsonEncode(record)),
        throwsA(_failure(ModelConfigurationFailureKind.load)),
      );
    }
  });
}

final class _Store implements SecureValueStore {
  String? value;
  int writes = 0;
  bool failWrite = false, failReadBackOnce = false;
  bool _readBack = false;
  Completer<void>? writeBarrier;
  final writeStarted = Completer<void>();
  void resetReadBack() => _readBack = false;
  @override
  Future<String?> read(String key) async {
    if (_readBack && failReadBackOnce) {
      failReadBackOnce = false;
      _readBack = false;
      throw StateError('synthetic private read error');
    }
    return value;
  }

  @override
  Future<void> write(String key, String data) async {
    writes++;
    if (!writeStarted.isCompleted) writeStarted.complete();
    if (writeBarrier != null) await writeBarrier!.future;
    if (failWrite) throw StateError('synthetic private write error');
    value = data;
    _readBack = true;
  }
}
