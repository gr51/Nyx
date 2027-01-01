// 定义不携带凭据、正文或底层异常的生成失败分类。
enum ChatFailureKind {
  notConfigured,
  resourcesUnavailable,
  resourcesChanged,
  resourceProcessing,
  personaUnavailable,
  connectionLoad,
  invalidConnection,
  authentication,
  endpointNotFound,
  rateLimited,
  redirect,
  request,
  timeout,
  invalidResponse,
  interrupted,
  emptyResponse,
  unsupportedResponse,
  requestTooLarge,
  imageTooLarge,
  imageUnavailable,
  responseTooLarge,
  length,
  contentFilter,
}

enum ChatFailurePhase { beforeResponse, responseRejected, responseAccepted }

/// Carries only allowlisted classification, phase, HTTP status, and optional
/// integer context limit, never raw provider response bodies.
final class ChatFailure implements Exception {
  const ChatFailure(
    this.kind, {
    this.phase = ChatFailurePhase.beforeResponse,
    this.statusCode,
    this.reportedContextLimit,
  }) : assert(statusCode == null || (statusCode >= 100 && statusCode <= 599)),
       assert(reportedContextLimit == null || reportedContextLimit > 0);

  final ChatFailureKind kind;
  final ChatFailurePhase phase;
  final int? statusCode;
  final int? reportedContextLimit;

  bool get permitsOrderedFallback =>
      phase == ChatFailurePhase.responseRejected &&
      (kind == ChatFailureKind.request ||
          kind == ChatFailureKind.rateLimited) &&
      const {429, 502, 503, 504}.contains(statusCode);

  ChatFailure atPhase(ChatFailurePhase value) => ChatFailure(
    kind,
    phase: value,
    statusCode:
        value == ChatFailurePhase.beforeResponse ||
            (value == ChatFailurePhase.responseAccepted && statusCode != 200)
        ? null
        : statusCode,
    reportedContextLimit: reportedContextLimit,
  );

  @override
  String toString() => 'ChatFailure(${kind.name})';
}
