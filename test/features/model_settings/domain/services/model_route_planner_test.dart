// 验证直接模型与本地组的纯路由规划，快照隔离以及上游组标识不被解析。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/services/model_route_planner.dart';

const a = ModelReference(providerId: 'a', modelId: 'group/remote');
const b = ModelReference(providerId: 'b', modelId: 'model-b');
ModelProvider provider(
  String id,
  String model, {
  String key = 'synthetic-key',
}) => ModelProvider(
  id: id,
  name: id,
  baseUrl: 'https://example.invalid/$id/v1',
  apiKey: key,
  modelIds: [model],
);
ModelConfiguration config(
  ModelRoutingStrategy strategy, {
  ModelReference? picked,
  int maxAttempts = 1,
}) => ModelConfiguration(
  providers: [provider('a', a.modelId), provider('b', b.modelId)],
  groups: [
    ModelRoutingGroup(
      id: 'daily',
      name: '日常',
      members: [a, b],
      strategy: strategy,
      picked: picked,
      maxAttempts: maxAttempts,
      version: 3,
    ),
  ],
  currentTarget: const RoutingModelTarget('daily'),
);

void main() {
  test('空配置不解析目标；纯读摘要不进行轮询', () {
    expect(ModelRoutePlanner.resolve(ModelConfiguration()), isNull);
    final value = config(ModelRoutingStrategy.roundRobin);
    expect(value.label(value.currentTarget), '日常');
    expect(ModelRoutePlanner.resolve(value)!.candidates.single.reference, a);
    expect(ModelRoutePlanner.resolve(value)!.candidates.single.reference, a);
  });
  test('远端group标识原样发送，不按前缀当本地路由', () {
    final value = config(
      ModelRoutingStrategy.manual,
      picked: b,
    ).select(const DirectModelTarget(a));
    final plan = ModelRoutePlanner.resolve(value)!;
    expect(plan.candidates, hasLength(1));
    expect(plan.candidates.single.connection.modelId, 'group/remote');
    expect(plan.target, const DirectModelTarget(a));
    expect(plan.groupVersion, isNull);
  });
  test('手动只解析所选项，轮询由提交位置取模，按序受请求预算约束', () {
    expect(
      ModelRoutePlanner.resolve(config(ModelRoutingStrategy.manual, picked: b))!
          .candidates
          .single
          .reference,
      b,
    );
    for (var index = 0; index < 7; index++) {
      final plan = ModelRoutePlanner.resolve(
        config(ModelRoutingStrategy.roundRobin),
        rotationIndex: index,
      )!;
      expect(plan.candidates.single.reference, index.isEven ? a : b);
      expect(plan.rotationIndex, index);
      expect(plan.groupVersion, 3);
    }
    expect(
      ModelRoutePlanner.resolve(
        config(ModelRoutingStrategy.ordered, maxAttempts: 1),
      )!.candidates,
      hasLength(1),
    );
    final both = ModelRoutePlanner.resolve(
      config(ModelRoutingStrategy.ordered, maxAttempts: 2),
    )!;
    expect(both.candidates.map((c) => c.reference), [a, b]);
  });
  test('已解析连接和候选不可变，不被后续改密钥、删除及切换污染', () {
    final value = config(ModelRoutingStrategy.ordered, maxAttempts: 2);
    final plan = ModelRoutePlanner.resolve(value)!;
    final changed = value
        .putProvider(provider('a', a.modelId, key: 'replacement'))
        .select(const DirectModelTarget(b));
    expect(changed.connection(a)!.apiKey, 'replacement');
    expect(plan.candidates.first.connection.apiKey, 'synthetic-key');
    expect(plan.target, const RoutingModelTarget('daily'));
    expect(
      () => plan.candidates.add(
        ModelExecutionCandidate(
          reference: a,
          connection: changed.connection(a)!,
        ),
      ),
      throwsUnsupportedError,
    );
    expect(plan.toString(), isNot(contains('synthetic-key')));
  });
}
