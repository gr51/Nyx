// 定义兼容接口的连接、自定义请求参数与可选请求超时，并隐藏字符串表示中的全部敏感字段。
import 'model_protocol.dart';

/// A local OpenAI-compatible connection. Never include its fields in logs.
class ModelConnection {
  const ModelConnection({
    required this.baseUrl,
    required this.apiKey,
    required this.modelId,
    this.headers = const {},
    this.extraBody = const {},
    this.protocol = ModelProtocol.openAiChat,
    this.reasoningEffort = ReasoningEffort.auto,
    this.thinkingMode = ThinkingMode.auto,
    this.defaultUserAgent = DefaultUserAgent.browser,
    this.streaming = true,
    this.contextTokens,
    this.requestTimeoutSeconds,
    this.maxRetries = 0,
  });

  /// 路由执行计划的总时限为 30 分钟，单次请求上限须留出余量。
  static const minRequestTimeoutSeconds = 10;
  static const maxRequestTimeoutSeconds = 1500;
  static const minMaxRetries = 0;
  static const maxMaxRetries = 5;

  static bool validRequestTimeout(int? seconds) =>
      seconds == null ||
      (seconds >= minRequestTimeoutSeconds &&
          seconds <= maxRequestTimeoutSeconds);

  static bool validMaxRetries(int count) =>
      count >= minMaxRetries && count <= maxMaxRetries;

  final String baseUrl;
  final String apiKey;
  final String modelId;
  final Map<String, String> headers;
  final Map<String, Object?> extraBody;
  final ModelProtocol protocol;
  final ReasoningEffort reasoningEffort;
  final ThinkingMode thinkingMode;
  final DefaultUserAgent defaultUserAgent;
  final bool streaming;

  /// 该模型单独指定的上下文窗口（token）；为空时沿用全局默认或自动推断。
  final int? contextTokens;

  /// 单次请求从发出到完整收完响应的最长时间；为空时使用传输层默认值。
  final int? requestTimeoutSeconds;

  /// 瞬时错误（超时、网络中断、429、5xx）在未输出正文前的自动重试次数（0 表示不自动重试）。
  final int maxRetries;

  @override
  String toString() => 'ModelConnection(<redacted>)';
}
