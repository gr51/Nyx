// 保存供应商凭据、不可变的自定义请求参数与已添加模型，并生成连接快照。
import 'model_connection.dart';
import 'model_request_parameters_validation.dart';

final class ModelProvider {
  static const maxHeaders = ModelRequestParametersValidation.maxHeaders;
  static const maxHeaderNameLength =
      ModelRequestParametersValidation.maxHeaderNameLength;
  static const maxHeaderValueLength =
      ModelRequestParametersValidation.maxHeaderValueLength;
  static const maxExtraBodyBytes =
      ModelRequestParametersValidation.maxExtraBodyBytes;
  static const maxExtraBodyDepth =
      ModelRequestParametersValidation.maxExtraBodyDepth;

  ModelProvider({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.apiKey,
    required List<String> modelIds,
    Map<String, String> headers = const {},
    Map<String, Object?> extraBody = const {},
  }) : modelIds = List.unmodifiable(modelIds),
       headers = ModelRequestParametersValidation.normalizeHeaders(headers),
       extraBody = ModelRequestParametersValidation.normalizeExtraBody(
         extraBody,
       );

  final String id;
  final String name;
  final String baseUrl;
  final String apiKey;
  final List<String> modelIds;
  final Map<String, String> headers;
  final Map<String, Object?> extraBody;

  ModelConnection connectionFor(String modelId) => ModelConnection(
    baseUrl: baseUrl,
    apiKey: apiKey,
    modelId: modelId,
    headers: headers,
    extraBody: extraBody,
  );

  @override
  String toString() => 'ModelProvider(<redacted>)';
}
