// 组合加密配置目录与显式模型发现，配置读取不执行路由或联网。
import 'package:http/http.dart' as http;
import 'package:nyx/core/platform/secure_value_store.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_protocol.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../services/model_catalog_client.dart';
import '../services/model_configuration_store.dart';

final class LocalModelConnectionRepository
    implements
        ModelContextBudgetReader,
        ModelProtocolCatalogRepository,
        ModelCancellableCatalogRepository {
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
  Future<int?> loadContextTokens() async {
    final config = await _store.load();
    return config.effectiveContextTokensFor(config.currentTarget);
  }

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
  }) => fetchModelsForProtocol(
    baseUrl: baseUrl,
    apiKey: apiKey,
    protocol: ModelProtocol.openAiChat,
    headers: headers,
  );

  @override
  Future<List<String>> fetchModelsForProtocol({
    required String baseUrl,
    required String apiKey,
    required ModelProtocol protocol,
    Map<String, String> headers = const {},
  }) => startModelCatalog(
    baseUrl: baseUrl,
    apiKey: apiKey,
    headers: headers,
    protocol: protocol,
  ).result;

  @override
  ModelCatalogRequest startModelCatalog({
    required String baseUrl,
    required String apiKey,
    required ModelProtocol protocol,
    Map<String, String> headers = const {},
  }) => ModelCatalogClient(
    clientFactory: _clientFactory,
    requestTimeout: _requestTimeout,
  ).start(baseUrl: baseUrl, apiKey: apiKey, headers: headers, protocol: protocol);
}
