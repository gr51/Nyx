// 验证供应商参数通过连接与执行计划形成不可变且脱敏的快照。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_validation.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/services/model_route_planner.dart';

void main() {
  test('直接构造执行计划也冻结候选的嵌套参数', () {
    const ref = ModelReference(providerId: 'p', modelId: 'm');
    final headers = {'X-Key': 'private-header'};
    final values = <Object?>[true, {'value': 3}];
    final body = <String, Object?>{'options': values};
    final input = [ModelExecutionCandidate(reference: ref, connection: ModelConnection(
      baseUrl: 'https://example.invalid/v1', apiKey: 'private-key', modelId: 'm',
      headers: headers, extraBody: body,
    ))];
    final plan = ModelExecutionPlan(target: const DirectModelTarget(ref),
      strategy: ModelRoutingStrategy.manual, candidates: input);
    input.clear(); headers.clear(); values.clear(); body.clear();
    final connection = plan.candidates.single.connection;
    expect(connection.headers, {'X-Key': 'private-header'});
    expect(connection.extraBody, {'options': [true, {'value': 3}]});
    expect(() => connection.headers.clear(), throwsUnsupportedError);
    expect(() => (connection.extraBody['options'] as List).clear(), throwsUnsupportedError);
  });

  test('调用者修改输入不影响供应商、连接和执行计划', () {
    final headers = {'X-Key': 'private-header'};
    final values = <Object?>[1, 'private-body'];
    final body = <String, Object?>{'options': values};
    final provider = ModelProvider(
      id: 'p', name: 'P', baseUrl: 'https://example.invalid/v1',
      apiKey: 'private-key', modelIds: ['m'], headers: headers, extraBody: body,
    );
    final configuration = ModelConfiguration(
      providers: [provider],
      currentTarget: const DirectModelTarget(ModelReference(providerId: 'p', modelId: 'm')),
    );
    final plan = ModelRoutePlanner.resolve(configuration)!;
    headers.clear();
    values.clear();
    body.clear();
    final connection = plan.candidates.single.connection;
    expect(connection.headers, {'X-Key': 'private-header'});
    expect(connection.extraBody, {'options': [1, 'private-body']});
    expect(provider.connectionFor('other').extraBody, connection.extraBody);
    expect(() => connection.headers.clear(), throwsUnsupportedError);
    expect(() => (connection.extraBody['options']! as List<Object?>).clear(), throwsUnsupportedError);
    expect(provider.toString(), 'ModelProvider(<redacted>)');
    expect(connection.toString(), 'ModelConnection(<redacted>)');
    expect(plan.toString(), isNot(contains('private')));
  });

  test('直接连接规范化时也冻结参数并保留默认空配置', () {
    final headers = {'Authorization': 'custom'};
    final body = <String, Object?>{'top_k': 4};
    final normalized = ModelConnectionValidation.normalize(ModelConnection(
      baseUrl: ' https://example.invalid/v1/ ', apiKey: '', modelId: ' m ',
      headers: headers, extraBody: body,
    ));
    headers.clear();
    body.clear();
    expect(normalized.headers, {'Authorization': 'custom'});
    expect(normalized.extraBody, {'top_k': 4});
    expect(normalized.modelId, 'm');
    const old = ModelConnection(baseUrl: 'https://example.invalid', apiKey: '', modelId: 'm');
    expect(old.headers, isEmpty);
    expect(old.extraBody, isEmpty);
  });
}
