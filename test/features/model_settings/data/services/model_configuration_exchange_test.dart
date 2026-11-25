// 覆盖配置导出不含密钥、导入不覆盖现有模型以及引用重映射。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_exchange.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/services/model_configuration_import.dart';

void main() {
  test('roundtrip omits secrets and import appends fresh provider/group ids', () {
    final source = ModelConfiguration(providers: [
      ModelProvider(id: 'provider-one', name: 'A', baseUrl: 'https://api.example/v1', apiKey: 'secret', modelIds: ['model-a']),
    ], groups: [ModelRoutingGroup(id: 'group-one', name: 'G', members: [const ModelReference(providerId: 'provider-one', modelId: 'model-a')], strategy: ModelRoutingStrategy.ordered)]);
    final text = ModelConfigurationExchange.encode(source);
    expect(text, isNot(contains('secret')));
    final imported = ModelConfigurationExchange.parse(utf8.encode(text));
    expect(imported.providers.single.apiKey, isEmpty);
    final current = ModelConfiguration(providers: [ModelProvider(id: 'existing', name: 'Existing', baseUrl: 'https://other.example/v1', apiKey: 'keep', modelIds: ['m'])]);
    final appended = appendModelConfiguration(current, imported);
    expect(appended.providers, hasLength(2));
    expect(appended.providers.first.apiKey, 'keep');
    expect(appended.providers.last.id, isNot(imported.providers.single.id));
    expect(appended.groups.single.members.single.providerId, appended.providers.last.id);
    expect(appended.currentTarget, isNull);
  });
  test('rejects auth URL and unknown credential field', () {
    expect(() => ModelConfigurationExchange.parse(utf8.encode(jsonEncode({
      'format': 'nyx-model-configuration', 'version': 1,
      'providers': [{'id':'x','name':'X','baseUrl':'https://user@api.example','apiKey':'bad','modelIds':['m']}], 'groups': [],
    }))), throwsFormatException);
  });
}
