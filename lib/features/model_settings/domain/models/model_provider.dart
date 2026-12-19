// 保存供应商凭据、不可变的自定义请求参数、可选请求超时与已添加模型，并生成连接快照。
import 'model_connection.dart';
import 'model_request_parameters_validation.dart';
import 'model_protocol.dart';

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
    this.protocol = ModelProtocol.openAiChat,
    this.reasoningEffort = ReasoningEffort.auto,
    this.thinkingMode = ThinkingMode.auto,
    this.defaultUserAgent = DefaultUserAgent.browser,
    this.streaming = true,
    Map<String, bool> modelStreaming = const {},
    this.requestTimeoutSeconds,
    this.maxRetries = 0,
  }) : modelIds = List.unmodifiable(modelIds),
       headers = ModelRequestParametersValidation.normalizeHeaders(headers),
       extraBody = ModelRequestParametersValidation.normalizeExtraBody(
         extraBody,
       ),
       modelStreaming = Map.unmodifiable(modelStreaming);

  final String id;
  final String name;
  final String baseUrl;
  final String apiKey;
  final List<String> modelIds;
  final Map<String, String> headers;
  final Map<String, Object?> extraBody;
  final ModelProtocol protocol;
  final ReasoningEffort reasoningEffort;
  final ThinkingMode thinkingMode;
  final DefaultUserAgent defaultUserAgent;
  final bool streaming;
  final Map<String, bool> modelStreaming;

  /// 为空时沿用传输层默认超时。
  final int? requestTimeoutSeconds;

  /// 单次请求的自动重试次数（0–5）。
  final int maxRetries;

  bool isStreaming(String modelId) => modelStreaming[modelId] ?? streaming;

  ModelProvider withThinkingMode(ThinkingMode value) => thinkingMode == value
      ? this
      : ModelProvider(
          id: id,
          name: name,
          baseUrl: baseUrl,
          apiKey: apiKey,
          modelIds: modelIds,
          headers: headers,
          extraBody: extraBody,
          protocol: protocol,
          reasoningEffort: reasoningEffort,
          thinkingMode: value,
          defaultUserAgent: defaultUserAgent,
          streaming: streaming,
          modelStreaming: modelStreaming,
          requestTimeoutSeconds: requestTimeoutSeconds,
          maxRetries: maxRetries,
        );

  ModelConnection connectionFor(String modelId) => ModelConnection(
    baseUrl: baseUrl,
    apiKey: apiKey,
    modelId: modelId,
    headers: headers,
    extraBody: extraBody,
    protocol: protocol,
    reasoningEffort: reasoningEffort,
    thinkingMode: thinkingMode,
    defaultUserAgent: defaultUserAgent,
    streaming: isStreaming(modelId),
    requestTimeoutSeconds: requestTimeoutSeconds,
    maxRetries: maxRetries,
  );

  @override
  String toString() => 'ModelProvider(<redacted>)';
}
