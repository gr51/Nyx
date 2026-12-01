// 提供合成模型目录和可模拟提交失败的内存安全存储，供备份事务测试共用。
import 'package:nyx/core/platform/secure_value_store.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';

ModelConfiguration backupConfiguration({
  String key = 'synthetic-secret',
  String baseUrl = 'https://example.invalid/v1',
  Map<String, String> headers = const {},
  Map<String, Object?> extraBody = const {},
}) => ModelConfiguration(
  providers: [ModelProvider(id: 'provider-one', name: '合成供应商', baseUrl: baseUrl, apiKey: key,
    modelIds: const ['model-a'], headers: headers, extraBody: extraBody)],
  groups: [ModelRoutingGroup(id: 'group-one', name: '合成路由组', strategy: ModelRoutingStrategy.ordered,
    members: const [ModelReference(providerId: 'provider-one', modelId: 'model-a')])],
  currentTarget: const RoutingModelTarget('group-one'),
);

final class BackupMemorySecureStore implements SecureValueStore {
  final Map<String, String> values = {};
  bool failNextWrite = false;
  bool failAfterNextWrite = false;
  int writes = 0;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String next) async {
    writes += 1;
    if (failNextWrite) {
      failNextWrite = false;
      throw StateError('Synthetic storage failure');
    }
    values[key] = next;
    if (failAfterNextWrite) {
      failAfterNextWrite = false;
      throw StateError('Synthetic acknowledgement failure');
    }
  }
}
