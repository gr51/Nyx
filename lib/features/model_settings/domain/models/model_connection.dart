// 定义兼容接口的地址、密钥与模型连接数据，并隐藏字符串表示中的敏感字段。
/// A local OpenAI-compatible connection. Never include its fields in logs.
class ModelConnection {
  const ModelConnection({
    required this.baseUrl,
    required this.apiKey,
    required this.modelId,
  });

  final String baseUrl;
  final String apiKey;
  final String modelId;

  @override
  String toString() => 'ModelConnection(<redacted>)';
}
