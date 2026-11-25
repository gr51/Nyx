// 验证目录缓存、显式刷新、供应商隔离与端点修订，不让迟到结果改变草稿。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_failure.dart';
import 'package:nyx/features/model_settings/presentation/view_models/model_provider_view_model.dart';

import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/model_settings_fixture.dart';

void main() {
  late MemoryModelConnectionRepository repository;
  late ModelProviderViewModel model;
  setUp(() {
    repository = MemoryModelConnectionRepository();
    model = ModelProviderViewModel(
      repository: repository,
      configuration: ModelConfiguration(),
    );
    model.name.text = '合成供应商';
    model.baseUrl.text = 'https://example.invalid/v1';
    model.apiKey.text = 'test-key';
  });
  tearDown(() => model.dispose());

  test('显式获取规范化端点，目录不等于已添加模型', () async {
    model.baseUrl.text = ' https://example.invalid/v1/ ';
    model.apiKey.text = ' test-key ';
    repository.modelIds = ['model-a', 'model-b'];
    expect(repository.fetchAttempts, 0);
    await model.fetchModels();
    expect(repository.lastRequestedBaseUrl, 'https://example.invalid/v1');
    expect(repository.lastRequestedApiKey, 'test-key');
    expect(model.catalog, ['model-a', 'model-b']);
    expect(model.modelIds, isEmpty);
    expect(repository.saveAttempts, 0);
  });

  for (final ids in <List<String>>[
    [],
    ['model-a'],
  ]) {
    test('缓存包括空目录不重取，只有显式刷新发请求 ${ids.length}', () async {
      repository.modelIds = ids;
      await model.fetchModels();
      await model.fetchModels();
      expect(model.hasCatalog, isTrue);
      expect(repository.fetchAttempts, 1);
      await model.fetchModels(refresh: true);
      expect(repository.fetchAttempts, 2);
    });
  }

  test('刷新失败保留候选缓存和已添加项', () async {
    repository.modelIds = ['cached-model'];
    model.addModels(['manual-model'], expectedRevision: model.endpointRevision);
    await model.fetchModels();
    repository.fetchFailure = const ModelConnectionFailure(
      ModelConnectionFailureKind.authentication,
    );
    await model.fetchModels(refresh: true);
    expect(model.catalog, ['cached-model']);
    expect(model.modelIds, ['manual-model']);
    expect(model.catalogError, '认证失败，检查地址和 API Key。');
    expect(await model.save(), isNotNull);
    expect(repository.configuration.providers.single.modelIds, [
      'manual-model',
    ]);
  });

  test('目录请求防重复但不阻塞手填保存', () async {
    final pending = Completer<List<String>>();
    repository.fetchBarrier = pending.future;
    final fetching = model.fetchModels();
    await model.fetchModels(refresh: true);
    expect(repository.fetchAttempts, 1);
    model.addModels(['manual-model'], expectedRevision: model.endpointRevision);
    expect(await model.save(), isNotNull);
    pending.complete(['listed-model']);
    await fetching;
    expect(model.modelIds, ['manual-model']);
  });

  test('地址 A 到 B 再到 A 拒绝旧响应和旧选择', () async {
    final pending = Completer<List<String>>();
    repository.fetchBarrier = pending.future;
    final revision = model.endpointRevision;
    final fetching = model.fetchModels();
    model.baseUrl.text = 'https://other.invalid/v1';
    model.baseUrl.text = 'https://example.invalid/v1';
    pending.complete(['old-model']);
    await fetching;
    expect(model.hasCatalog, isFalse);
    expect(model.addModels(['old-model'], expectedRevision: revision), isFalse);
    expect(model.modelIds, isEmpty);
  });

  test('只改名称或添加模型保留目录，改密钥失效但不删已添加项', () async {
    repository.modelIds = ['chosen-model'];
    await model.fetchModels();
    model.name.text = '另一名称';
    model.addModels(['chosen-model'], expectedRevision: model.endpointRevision);
    expect(model.hasCatalog, isTrue);
    model.apiKey.text = 'other-test-key';
    expect(model.hasCatalog, isFalse);
    expect(model.modelIds, ['chosen-model']);
  });

  test('新端点请求不被旧请求阻塞，旧结果不清除新忙碌状态', () async {
    final oldReply = Completer<List<String>>();
    repository.fetchBarrier = oldReply.future;
    final oldFetch = model.fetchModels();
    model.baseUrl.text = 'https://replacement.invalid/v1';
    final newReply = Completer<List<String>>();
    repository.fetchBarrier = newReply.future;
    final newFetch = model.fetchModels();
    oldReply.complete(['stale-model']);
    await oldFetch;
    expect(model.fetching, isTrue);
    expect(model.catalog, isEmpty);
    newReply.complete(['current-model']);
    await newFetch;
    expect(model.catalog, ['current-model']);
  });

  test('供应商草稿间不共享候选、选择或迟到通知', () async {
    final pending = Completer<List<String>>();
    repository.fetchBarrier = pending.future;
    final other = ModelProviderViewModel(
      repository: repository,
      configuration: ModelConfiguration(),
    );
    addTearDown(other.dispose);
    var notifications = 0;
    model.addListener(() => notifications++);
    final fetching = model.fetchModels();
    final before = notifications;
    model.dispose();
    pending.complete(['late-model']);
    await fetching;
    expect(other.catalog, isEmpty);
    expect(other.modelIds, isEmpty);
    expect(notifications, before);
    // Replace the disposed test owner for the standard teardown.
    model = ModelProviderViewModel(
      repository: repository,
      configuration: ModelConfiguration(),
    );
  });

  test('复制供应商只在显式保存后新增且不复制密钥或改变目标', () async {
    final configuration = modelConfigurationFixture(
      withGroup: true,
      currentTarget: const RoutingModelTarget('route-a'),
    );
    repository.configuration = configuration;
    final source = configuration.providers.first;
    final copy = ModelProviderViewModel(
      repository: repository,
      configuration: configuration,
      provider: source,
      duplicate: true,
    );
    addTearDown(copy.dispose);

    expect(copy.id, isNot(source.id));
    expect(copy.name.text, '${source.name}（副本）');
    expect(copy.baseUrl.text, source.baseUrl);
    expect(copy.apiKey.text, isEmpty);
    expect(copy.modelIds, source.modelIds);
    expect(copy.dirty, isTrue);
    expect(repository.configuration, same(configuration));
    expect(repository.saveAttempts, 0);
    expect(repository.fetchAttempts, 0);

    final saved = await copy.save();
    expect(saved, isNotNull);
    expect(saved!.providers.length, configuration.providers.length + 1);
    expect(saved.provider(source.id), same(source));
    expect(saved.provider(copy.id)!.apiKey, isEmpty);
    expect(saved.provider(copy.id)!.modelIds, source.modelIds);
    expect(saved.groups, configuration.groups);
    expect(saved.currentTarget, configuration.currentTarget);
    expect(copy.dirty, isFalse);
    expect(repository.fetchAttempts, 0);
  });

  test('供应商复制草稿不覆盖并发配置，重新读取也不恢复源密钥', () async {
    final configuration = modelConfigurationFixture();
    repository.configuration = configuration;
    final copy = ModelProviderViewModel(
      repository: repository,
      configuration: configuration,
      provider: configuration.providers.first,
      duplicate: true,
    );
    addTearDown(copy.dispose);
    final concurrent = configuration
        .select(const DirectModelTarget(testReferenceB))
        .withRevision(configuration.revision + 1);
    repository.configuration = concurrent;

    expect(await copy.save(), isNull);
    expect(copy.conflict, isTrue);
    expect(copy.dirty, isTrue);
    expect(repository.configuration, same(concurrent));
    await copy.reload();
    expect(copy.apiKey.text, isEmpty);
    expect(repository.configuration.provider(copy.id), isNull);
    expect(repository.fetchAttempts, 0);
  });
}
