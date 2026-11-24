// 验证路由草稿的成员顺序、策略预算、版本和显式手动选择。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/presentation/view_models/model_routing_view_model.dart';
import 'package:nyx/features/model_settings/presentation/view_models/model_settings_view_model.dart';

import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/model_settings_fixture.dart';

void main() {
  late MemoryModelConnectionRepository repository;
  late ModelRoutingViewModel model;
  setUp(() {
    repository = MemoryModelConnectionRepository()
      ..configuration = modelConfigurationFixture();
    model = ModelRoutingViewModel(
      repository: repository,
      configuration: repository.configuration,
    );
    model.name.text = '合成路由';
  });
  tearDown(() => model.dispose());

  test('默认手动模式必须显式选择成员，不自动挑第一个', () async {
    expect(model.strategy, ModelRoutingStrategy.manual);
    expect(await model.save(), isNull);
    model.addMembers([testReferenceA, testReferenceB]);
    expect(model.picked, isNull);
    expect(await model.save(), isNull);
    expect(model.membersError, '选择一个手动使用的模型。');
    model.pick(testReferenceB);
    expect(await model.save(), isNotNull);
    expect(repository.configuration.groups.single.picked, testReferenceB);
    expect(repository.configuration.currentTarget, isNull);
    expect(repository.fetchAttempts, 0);
  });

  test('重排支持按钮与拖动索引，去重不破坏顺序', () {
    model.addMembers([testReferenceA, testReferenceB, testReferenceA]);
    expect(model.members, [testReferenceA, testReferenceB]);
    model.move(0, 1);
    expect(model.members, [testReferenceB, testReferenceA]);
    model.reorder(0, 2);
    expect(model.members, [testReferenceA, testReferenceB]);
  });

  test('移除手动成员不静默选替代项', () async {
    model.addMembers([testReferenceA, testReferenceB]);
    model.pick(testReferenceA);
    model.remove(testReferenceA);
    expect(model.picked, isNull);
    expect(await model.save(), isNull);
    model.pick(testReferenceB);
    expect(await model.save(), isNotNull);
  });

  test('按序备用默认两次，预算随成员收缩且轮询只一次', () async {
    model.addMembers([testReferenceA, testReferenceB]);
    model.setStrategy(ModelRoutingStrategy.ordered);
    expect(model.maxAttempts, 2);
    model.setMaxAttempts(3);
    expect(await model.save(), isNull);
    expect(model.attemptsError, isNotNull);
    model.setMaxAttempts(2);
    model.remove(testReferenceA);
    expect(model.maxAttempts, 1);
    model.setStrategy(ModelRoutingStrategy.roundRobin);
    expect(model.maxAttempts, 1);
    expect(await model.save(), isNotNull);
  });

  test('改名称不增路由版本，改变成员顺序会增加', () async {
    repository.configuration = modelConfigurationFixture(withGroup: true);
    final editor = ModelRoutingViewModel(
      repository: repository,
      configuration: repository.configuration,
      group: repository.configuration.groups.single,
    );
    addTearDown(editor.dispose);
    editor.name.text = '只改名称';
    await editor.save();
    expect(repository.configuration.groups.single.version, 1);
    editor.move(0, 1);
    await editor.save();
    expect(repository.configuration.groups.single.version, 2);
  });

  test('列表手动切换不改变全局目标，持久化成功后才更新', () async {
    repository.configuration = modelConfigurationFixture(
      withGroup: true,
      currentTarget: const DirectModelTarget(testReferenceA),
    );
    final list = ModelSettingsViewModel(repository: repository);
    addTearDown(list.dispose);
    await list.load();
    await list.pickMember(list.configuration.groups.single, testReferenceB);
    expect(
      list.configuration.currentTarget,
      const DirectModelTarget(testReferenceA),
    );
    expect(list.configuration.groups.single.picked, testReferenceB);
    expect(list.configuration.groups.single.version, 2);
    await list.select(const RoutingModelTarget('route-a'));
    expect(
      list.configuration.currentTarget,
      const RoutingModelTarget('route-a'),
    );
  });

  test('保存失败不清草稿，独立编辑不影响另一个编辑器', () async {
    final other = ModelRoutingViewModel(
      repository: repository,
      configuration: repository.configuration,
    );
    addTearDown(other.dispose);
    model.addMembers([testReferenceA]);
    model.pick(testReferenceA);
    repository.failSave = true;
    expect(await model.save(), isNull);
    expect(model.dirty, isTrue);
    expect(other.members, isEmpty);
    repository.failSave = false;
    expect(await model.save(), isNotNull);
    expect(model.dirty, isFalse);
  });
}
