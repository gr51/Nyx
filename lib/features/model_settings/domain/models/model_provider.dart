// 保存一个供应商的连接凭据与已添加模型，目录候选不自动写入此列表。
import 'model_connection.dart';

final class ModelProvider {
  ModelProvider({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.apiKey,
    required List<String> modelIds,
  }) : modelIds = List.unmodifiable(modelIds);

  final String id;
  final String name;
  final String baseUrl;
  final String apiKey;
  final List<String> modelIds;

  ModelConnection connectionFor(String modelId) =>
      ModelConnection(baseUrl: baseUrl, apiKey: apiKey, modelId: modelId);

  @override
  String toString() => 'ModelProvider(<redacted>)';
}
