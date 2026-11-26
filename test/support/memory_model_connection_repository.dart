// 提供可延迟和失败的配置仓库替身，旧连接夹具映射为单供应商配置。
import 'package:nyx/features/model_settings/data/services/model_configuration_mapper.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration_failure.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/model_settings/domain/services/model_configuration_validation.dart';

final class MemoryModelConnectionRepository
    implements ModelConnectionRepository {
  ModelConfiguration configuration = ModelConfiguration();
  ModelConnection? get connection => switch (configuration.currentTarget) {
    DirectModelTarget(:final reference) => configuration.connection(reference),
    _ => null,
  };
  set connection(ModelConnection? value) => configuration = value == null
      ? ModelConfiguration()
      : ModelConfigurationMapper.fromLegacy(value);

  bool failLoad = false;
  bool failSave = false;
  Object? fetchFailure;
  List<String> modelIds = const ['test-model'];
  Future<ModelConnection?>? loadBarrier;
  Future<ModelConfiguration>? configurationLoadBarrier;
  Future<void>? saveBarrier;
  Future<List<String>>? fetchBarrier;
  String? lastRequestedBaseUrl;
  String? lastRequestedApiKey;
  Map<String, String>? lastRequestedHeaders;
  int loadAttempts = 0;
  int saveAttempts = 0;
  int fetchAttempts = 0;

  @override
  Future<ModelConfiguration> loadConfiguration() async {
    loadAttempts++;
    if (failLoad) throw const FormatException('test load failure');
    if (configurationLoadBarrier != null) return configurationLoadBarrier!;
    if (loadBarrier != null) {
      final value = await loadBarrier!;
      return value == null
          ? ModelConfiguration()
          : ModelConfigurationMapper.fromLegacy(value);
    }
    return configuration;
  }

  @override
  Future<ModelConfiguration> commitConfiguration(
    ModelConfiguration value, {
    required int expectedRevision,
  }) async {
    saveAttempts++;
    final barrier = saveBarrier;
    if (barrier != null) await barrier;
    if (failSave) {
      throw const ModelConfigurationFailure(ModelConfigurationFailureKind.save);
    }
    if (configuration.revision != expectedRevision) {
      throw const ModelConfigurationFailure(
        ModelConfigurationFailureKind.conflict,
      );
    }
    ModelConfigurationValidation.check(value);
    return configuration = value.withRevision(expectedRevision + 1);
  }

  @override
  Future<List<String>> fetchModels({
    required String baseUrl,
    required String apiKey,
    Map<String, String> headers = const {},
  }) async {
    fetchAttempts++;
    lastRequestedBaseUrl = baseUrl;
    lastRequestedApiKey = apiKey;
    lastRequestedHeaders = Map.unmodifiable(headers);
    final barrier = fetchBarrier;
    final ids = barrier == null ? modelIds : await barrier;
    final failure = fetchFailure;
    if (failure != null) throw failure;
    return List.unmodifiable(ids);
  }
}
