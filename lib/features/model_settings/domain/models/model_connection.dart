// 定义兼容接口的连接及自定义请求参数，并隐藏字符串表示中的全部敏感字段。
/// A local OpenAI-compatible connection. Never include its fields in logs.
class ModelConnection {
  const ModelConnection({
    required this.baseUrl,
    required this.apiKey,
    required this.modelId,
    this.headers = const {},
    this.extraBody = const {},
  });

  final String baseUrl;
  final String apiKey;
  final String modelId;
  final Map<String, String> headers;
  final Map<String, Object?> extraBody;

  @override
  String toString() => 'ModelConnection(<redacted>)';
}
