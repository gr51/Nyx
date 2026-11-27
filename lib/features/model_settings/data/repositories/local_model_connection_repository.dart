// 组合加密配置目录与显式模型发现，配置读取不执行路由或联网。
import 'package:http/http.dart' as http;
import 'package:nyx/core/platform/secure_value_store.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../services/model_catalog_client.dart';
import '../services/model_configuration_store.dart';

final class LocalModelConnectionRepository implements ModelContextBudgetReader {
  const LocalModelConnectionRepository({
    this._secureStore = const FlutterSecureValueStore(),
    this._clientFactory,
    this._requestTimeout = const Duration(seconds: 15),
  });
  static const storageKey = ModelConfigurationStore.storageKey;
  static const maxResponseBytes = ModelCatalogClient.maxResponseBytes;
  static const maxModelIds = ModelCatalogClient.maxModelIds;
  final SecureValueStore _secureStore;
  final http.Client Function()? _clientFactory;
  final Duration _requestTimeout;
  ModelConfigurationStore get _store => ModelConfigurationStore(_secureStore);

  @override
  Future<ModelConfiguration> loadConfiguration() => _store.load();

  @override
  Future<int?> loadContextTokens() async => (await _store.load()).contextTokens;

  @override
  Future<ModelConfiguration> commitConfiguration(
    ModelConfiguration value, {
    required int expectedRevision,
  }) => _store.commit(value, expectedRevision: expectedRevision);

  @override
  Future<List<String>> fetchModels({
    required String baseUrl,
    required String apiKey,
    Map<String, String> headers = const {},
  }) => ModelCatalogClient(
    clientFactory: _clientFactory,
    requestTimeout: _requestTimeout,
  ).fetch(baseUrl: baseUrl, apiKey: apiKey, headers: headers);
}
