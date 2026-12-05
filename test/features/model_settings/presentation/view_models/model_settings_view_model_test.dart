// 验证配置列表提交、供应商独立草稿与并发错误恢复，不调用真实服务。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/presentation/view_models/model_provider_view_model.dart';
import 'package:nyx/features/model_settings/presentation/view_models/model_settings_view_model.dart';

import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/model_settings_fixture.dart';

void main() {
  late MemoryModelConnectionRepository repository;
  late ModelSettingsViewModel model;
  setUp(() {
    repository = MemoryModelConnectionRepository()
      ..configuration = modelConfigurationFixture();
    model = ModelSettingsViewModel(repository: repository);
  });
  tearDown(() => model.dispose());

  ModelProviderViewModel editor() {
    final value = ModelProviderViewModel(
      repository: repository,
      configuration: repository.configuration,
      provider: repository.configuration.providers.first,
    );
    addTearDown(value.dispose);
    return value;
  }

  test('读取列表不自动请求或选择', () async {
    await model.load();
    expect(model.configuration.providers, hasLength(2));
    expect(model.configuration.currentTarget, isNull);
    expect(repository.loadAttempts, 1);
    expect(repository.fetchAttempts, 0);
    expect(repository.saveAttempts, 0);
  });

  test('初始读取失败禁止覆盖配置，重读恢复', () async {
    repository.failLoad = true;
    await model.load();
    expect(model.loadFailed, isTrue);
    expect(await model.select(const DirectModelTarget(testReferenceA)), isNull);
    expect(repository.saveAttempts, 0);
    repository.failLoad = false;
    await model.load();
    expect(model.error, isNull);
    expect(model.loaded, isTrue);
  });

  test('目标提交成功才选中且写入期间拒绝重复操作', () async {
    await model.load();
    final barrier = Completer<void>();
    repository.saveBarrier = barrier.future;
    final save = model.select(const DirectModelTarget(testReferenceA));
    expect(model.saving, isTrue);
    expect(model.configuration.currentTarget, isNull);
    expect(await model.select(const DirectModelTarget(testReferenceB)), isNull);
    barrier.complete();
    await save;
    expect(
      model.configuration.currentTarget,
      const DirectModelTarget(testReferenceA),
    );
    expect(repository.saveAttempts, 1);
    expect(repository.fetchAttempts, 0);
  });

  test('失败不改变当前目标，重试成功', () async {
    await model.load();
    repository.failSave = true;
    expect(await model.select(const DirectModelTarget(testReferenceA)), isNull);
    expect(model.configuration.currentTarget, isNull);
    repository.failSave = false;
    expect(
      await model.select(const DirectModelTarget(testReferenceA)),
      isNotNull,
    );
  });

  test('供应商保存失败保留草稿，不影响其他供应商', () async {
    final draft = editor();
    draft.name.text = '修改合成名称';
    repository.failSave = true;
    expect(await draft.save(), isNull);
    expect(draft.dirty, isTrue);
    expect(draft.saveError, '保存失败，请重试。');
    expect(repository.configuration.currentTarget, isNull);
    repository.failSave = false;
    final saved = await draft.save();
    expect(saved!.provider('provider-a')!.name, '修改合成名称');
    expect(saved.provider('provider-b')!.apiKey, 'test-key-b');
    expect(saved.currentTarget, const DirectModelTarget(testReferenceA));
    expect(draft.dirty, isFalse);
  });

  test('供应商字段校验不写入且不请求', () async {
    final draft = editor();
    draft.name.text = '';
    draft.baseUrl.text = 'bad-address';
    draft.apiKey.text = 'bad\nheader';
    expect(await draft.save(), isNull);
    expect(draft.nameError, isNotNull);
    expect(draft.addressError, isNotNull);
    expect(draft.keyError, isNotNull);
    expect(repository.saveAttempts, 0);
    expect(repository.fetchAttempts, 0);
  });

  test('可以保存无模型的供应商，并回填已有可用模型', () async {
    final draft = ModelProviderViewModel(
      repository: repository,
      configuration: repository.configuration,
    );
    addTearDown(draft.dispose);
    draft.name.text = '空供应商';
    draft.baseUrl.text = 'http://127.0.0.1:1234/v1';
    final saved = await draft.save();
    expect(saved!.provider(draft.id)!.modelIds, isEmpty);
    expect(saved.currentTarget, const DirectModelTarget(testReferenceA));
    expect(repository.fetchAttempts, 0);
  });

  test('旧修订提交冲突不覆盖其他修改，草稿保持直到明确重读', () async {
    final first = editor(), second = editor();
    first.name.text = '先提交';
    second.name.text = '待确认草稿';
    expect(await first.save(), isNotNull);
    expect(await second.save(), isNull);
    expect(second.conflict, isTrue);
    expect(second.name.text, '待确认草稿');
    expect(repository.configuration.provider('provider-a')!.name, '先提交');
    await second.reload();
    expect(second.name.text, '先提交');
    expect(second.dirty, isFalse);
  });

  test('保存中不覆盖后续程序编辑且拒绝重复写入', () async {
    final draft = editor();
    draft.name.text = '提交名称';
    final barrier = Completer<void>();
    repository.saveBarrier = barrier.future;
    final pending = draft.save();
    expect(await draft.save(), isNull);
    draft.name.text = '后续草稿';
    barrier.complete();
    await pending;
    expect(draft.name.text, '后续草稿');
    expect(draft.dirty, isTrue);
    expect(repository.configuration.provider('provider-a')!.name, '提交名称');
  });

  test('当前模型删除必须明确清除且关联变更一次提交', () async {
    repository.configuration = modelConfigurationFixture(
      currentTarget: const DirectModelTarget(testReferenceA),
    );
    final draft = editor();
    expect(draft.removeModel('model-a'), isFalse);
    expect(draft.removeModel('model-a', clearCurrent: true), isTrue);
    expect(repository.configuration.currentTarget, isNotNull);
    await draft.save();
    expect(repository.configuration.currentTarget, isNull);
    expect(repository.configuration.containsModel(testReferenceA), isFalse);
    expect(repository.saveAttempts, 1);
  });

  test('组引用阻止移除，远端路由标识保持原样', () async {
    repository.configuration = modelConfigurationFixture(withGroup: true);
    final draft = editor();
    expect(draft.references('model-a'), hasLength(1));
    expect(draft.removeModel('model-a', clearCurrent: true), isFalse);
    expect(draft.modelIds, contains('group/remote-route'));
  });

  test('销毁列表后迟到读取不通知', () async {
    final pending = Completer<ModelConfiguration>();
    repository.configurationLoadBarrier = pending.future;
    final detached = ModelSettingsViewModel(repository: repository);
    var count = 0;
    detached.addListener(() => count++);
    final load = detached.load();
    final before = count;
    detached.dispose();
    pending.complete(ModelConfiguration());
    await load;
    expect(count, before);
  });
}
