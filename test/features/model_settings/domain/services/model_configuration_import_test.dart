// 验证导入追加策略保留本机凭据，清空新供应商凭据并复制请求体参数。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/services/model_configuration_import.dart';

void main() {
  test('同 ID 导入追加新供应商，本机密钥、头值和当前目标保持', () {
    ModelProvider provider(String key, String header) => ModelProvider(
      id: 'same-id', name: 'P', baseUrl: 'https://example.invalid/v1',
      apiKey: key, modelIds: ['m'], headers: {'X-Key': header}, extraBody: {'top_k': 5},
    );
    final local = provider('keep-key', 'keep-header');
    const target = DirectModelTarget(ModelReference(providerId: 'same-id', modelId: 'm'));
    final current = ModelConfiguration(revision: 9, providers: [local], currentTarget: target);
    final imported = ModelConfiguration(providers: [provider('discard-key', 'discard-header')]);
    final result = appendModelConfiguration(current, imported);
    expect(result.revision, 9);
    expect(result.currentTarget, target);
    expect(result.providers.first, same(local));
    expect(result.providers.first.apiKey, 'keep-key');
    expect(result.providers.first.headers, {'X-Key': 'keep-header'});
    expect(result.providers.last.id, isNot(local.id));
    expect(result.providers.last.apiKey, isEmpty);
    expect(result.providers.last.headers, {'X-Key': ''});
    expect(result.providers.last.extraBody, {'top_k': 5});
    expect(imported.providers.single.headers, {'X-Key': 'discard-header'});
  });
}
