// 提供仅内存保存的合成模型连接配置，不执行目录读取或网络发现。
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/model_settings/domain/services/model_configuration_validation.dart';

final class SyntheticModelConnectionRepository
    implements ModelConnectionRepository {
  ModelConfiguration _configuration;

  SyntheticModelConnectionRepository()
    : _configuration = ModelConfiguration(
        providers: [
          ModelProvider(
            id: 'provider-synthetic',
            name: '本地测试',
            baseUrl: 'https://synthetic.invalid/v1',
            apiKey: '',
            modelIds: const ['nyx-synthetic'],
          ),
        ],
        currentTarget: const DirectModelTarget(
          ModelReference(
            providerId: 'provider-synthetic',
            modelId: 'nyx-synthetic',
          ),
        ),
      );

  @override
  Future<ModelConfiguration> loadConfiguration() async => _configuration;

  @override
  Future<ModelConfiguration> commitConfiguration(
    ModelConfiguration value, {
    required int expectedRevision,
  }) async {
    if (_configuration.revision != expectedRevision) {
      throw StateError('Synthetic configuration revision conflict');
    }
    ModelConfigurationValidation.check(value);
    return _configuration = value.withRevision(expectedRevision + 1);
  }

  @override
  Future<List<String>> fetchModels({
    required String baseUrl,
    required String apiKey,
  }) async {
    if (baseUrl != 'https://synthetic.invalid/v1' || apiKey.isNotEmpty) {
      throw StateError('Synthetic discovery is offline only');
    }
    return const ['nyx-synthetic'];
  }
}
