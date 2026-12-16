// 定义模型连接校验、存储与请求的失败类型，避免异常携带敏感数据。
enum ModelConnectionFailureKind {
  invalidAddress,
  insecureRemoteAddress,
  invalidApiKey,
  invalidModelId,
  load,
  save,
  authentication,
  modelsNotFound,
  rateLimited,
  redirect,
  timeout,
  responseTooLarge,
  invalidResponse,
  request,
}

/// Deliberately carries no URL, key, response body or underlying exception.
final class ModelConnectionFailure implements Exception {
  const ModelConnectionFailure(this.kind);

  final ModelConnectionFailureKind kind;

  @override
  String toString() => 'ModelConnectionFailure(${kind.name})';
}
