// 定义一次真实连接测试的成功与分类失败结果，失败摘要已截断并移除凭据。
enum ModelConnectionTestFailureKind {
  invalidConnection,
  noModel,
  unauthorized,
  modelNotFound,
  rateLimited,
  network,
  timeout,
  server,
  redirect,
  emptyReply,
  invalidResponse,
  request,
}

sealed class ModelConnectionTestResult {
  const ModelConnectionTestResult();
}

final class ModelConnectionTestSuccess extends ModelConnectionTestResult {
  const ModelConnectionTestSuccess({
    required this.firstTokenLatency,
    required this.excerpt,
  });

  final Duration firstTokenLatency;

  /// Start of the reply, already shortened for display.
  final String excerpt;
}

final class ModelConnectionTestFailure extends ModelConnectionTestResult {
  const ModelConnectionTestFailure(this.kind, {this.statusCode, this.summary});

  final ModelConnectionTestFailureKind kind;
  final int? statusCode;

  /// Truncated server error text with keys and bearer tokens replaced.
  final String? summary;

  @override
  String toString() => 'ModelConnectionTestFailure(${kind.name})';
}
