// 定义模型配置目录的纯读取、版本化提交与显式模型发现接口。
import '../models/model_configuration.dart';
import '../models/model_protocol.dart';

abstract interface class ModelConnectionRepository {
  /// Pure read; never resolves a group, advances rotation or accesses network.
  Future<ModelConfiguration> loadConfiguration();

  /// Commits the complete draft only if the stored revision still matches.
  Future<ModelConfiguration> commitConfiguration(
    ModelConfiguration value, {
    required int expectedRevision,
  });

  /// Optional discovery at the configured address; manual model IDs are valid.
  Future<List<String>> fetchModels({
    required String baseUrl,
    required String apiKey,
    Map<String, String> headers = const {},
  });
}

/// 按供应商协议发现模型，不影响仅提供通用目录的仓库。
abstract interface class ModelProtocolCatalogRepository {
  Future<List<String>> fetchModelsForProtocol({
    required String baseUrl,
    required String apiKey,
    required ModelProtocol protocol,
    Map<String, String> headers = const {},
  });
}

/// 单次目录发现的独立生命周期；关闭会中止传输，且可重复调用。
abstract interface class ModelCatalogRequest {
  Future<List<String>> get result;
  void close();
}

/// 可选的主动取消能力，保留原有仓库与协议目录接口的调用契约。
abstract interface class ModelCancellableCatalogRepository {
  ModelCatalogRequest startModelCatalog({
    required String baseUrl,
    required String apiKey,
    required ModelProtocol protocol,
    Map<String, String> headers = const {},
  });
}

/// 只向提示词预览提供全局上下文预算，不返回模型连接或凭据。
abstract interface class ModelContextBudgetReader implements ModelConnectionRepository {
  Future<int?> loadContextTokens();
}
