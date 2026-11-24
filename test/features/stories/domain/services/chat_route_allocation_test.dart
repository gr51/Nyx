// 验证轮询游标按组版本隔离且有界，重试和纯预检不消耗额外位置。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/domain/models/chat_routing.dart';
import 'package:nyx/features/stories/domain/services/chat_route_allocation.dart';

const _a = ModelReference(providerId: 'provider-a', modelId: 'a');
const _b = ModelReference(providerId: 'provider-a', modelId: 'b');
ModelConfiguration _config({
  int count = 1,
  String selected = 'route-0',
  int version = 1,
}) => ModelConfiguration(
  providers: [
    ModelProvider(
      id: 'provider-a',
      name: 'A',
      baseUrl: 'https://example.invalid/v1',
      apiKey: '',
      modelIds: ['a', 'b'],
    ),
  ],
  groups: [
    for (var i = 0; i < count; i++)
      ModelRoutingGroup(
        id: 'route-$i',
        name: '路由 $i',
        members: [_a, _b],
        strategy: ModelRoutingStrategy.roundRobin,
        version: version,
      ),
  ],
  currentTarget: RoutingModelTarget(selected),
);

void main() {
  test(
    'preview allocation is pure, modulo-bounded, and retry preserves next slot',
    () {
      final source = <ChatRoutingCursor>[];
      final first = ChatRouteAllocation.prepare(
        configuration: _config(),
        cursors: source,
      )!;
      expect(source, isEmpty);
      expect(first.plan.rotationIndex, 0);
      expect(first.cursors.single.nextIndex, 1);
      final retry = ChatRouteAllocation.prepare(
        configuration: _config(),
        cursors: first.cursors,
        retry: ChatTurnRouting.fromPlan(first.plan),
      )!;
      expect(retry.plan.rotationIndex, 0);
      expect(retry.cursors.single.nextIndex, 1);
      final next = ChatRouteAllocation.prepare(
        configuration: _config(),
        cursors: retry.cursors,
      )!;
      expect(next.plan.candidates.single.reference, _b);
      expect(next.cursors.single.nextIndex, 0);
      expect(() => first.cursors.clear(), throwsUnsupportedError);
    },
  );

  test('64 groups retain independent cursors; changed and deleted definitions are pruned', () {
    var cursors = <ChatRoutingCursor>[];
    for (var i = 0; i < 64; i++) {
      final allocation = ChatRouteAllocation.prepare(
        configuration: _config(count: 64, selected: 'route-$i'),
        cursors: cursors,
      )!;
      expect(allocation.plan.rotationIndex, 0);
      cursors = allocation.cursors;
    }
    expect(cursors, hasLength(64));
    final revisit = ChatRouteAllocation.prepare(
      configuration: _config(count: 64),
      cursors: cursors,
    )!;
    expect(revisit.plan.rotationIndex, 1);
    expect(revisit.cursors, hasLength(64));
    final revised = ChatRouteAllocation.prepare(
      configuration: _config(version: 2),
      cursors: revisit.cursors,
    )!;
    expect(revised.plan.rotationIndex, 0);
    expect(revised.cursors, hasLength(1));
    expect(revised.cursors.single.groupVersion, 2);
  });
}
