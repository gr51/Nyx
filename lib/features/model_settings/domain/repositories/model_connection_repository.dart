// 定义模型配置目录的纯读取、版本化提交与显式模型发现接口。
import '../models/model_configuration.dart';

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

/// 只向提示词预览提供全局上下文预算，不返回模型连接或凭据。
abstract interface class ModelContextBudgetReader implements ModelConnectionRepository {
  Future<int?> loadContextTokens();
}
