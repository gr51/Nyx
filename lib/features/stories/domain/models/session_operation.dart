// 持久会话后处理 operation 模型：绑定会话、分支、revision 与 swipe，支持幂等、过期拒绝和重启恢复。
enum SessionOperationKind {
  mvuSettlement('mvu_settlement'),
  ruleEvaluation('rule_evaluation'),
  memorySummary('memory_summary'),
  memoryIndex('memory_index'),
  imageGeneration('image_generation'),
  worldMapSync('world_map_sync'),
  volumeCompaction('volume_compaction');

  const SessionOperationKind(this.id);
  final String id;

  static SessionOperationKind? fromId(String? value) {
    for (final item in values) {
      if (item.id == value) return item;
    }
    return null;
  }
}

enum SessionOperationStatus {
  pending('pending'),
  running('running'),
  completed('completed'),
  stale('stale'),
  failed('failed');

  const SessionOperationStatus(this.id);
  final String id;

  bool get isTerminal =>
      this == completed || this == stale || this == failed;

  bool get isRecoverable => this == pending || this == running;

  static SessionOperationStatus? fromId(String? value) {
    for (final item in values) {
      if (item.id == value) return item;
    }
    return null;
  }
}

/// 绑定当前会话分支、修订号与回合 swipe 的持久化后处理操作。
final class SessionOperation {
  const SessionOperation({
    required this.id,
    required this.sessionId,
    required this.kind,
    required this.idempotencyKey,
    required this.branchKey,
    required this.sessionRevision,
    required this.turnId,
    required this.swipeIndex,
    required this.status,
    required this.attempt,
    required this.createdAt,
    required this.updatedAt,
    this.payload = const {},
    this.errorMessage,
  });

  final String id;
  final String sessionId;
  final SessionOperationKind kind;
  final String idempotencyKey;
  final String branchKey;
  final int sessionRevision;
  final String turnId;
  final int swipeIndex;
  final SessionOperationStatus status;
  final int attempt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final Map<String, Object?> payload;
  final String? errorMessage;

  /// 校验当前会话分支/回合/swipe 是否仍与该 operation 绑定一致。
  bool matchesBinding({
    required String liveBranchKey,
    required int liveSessionRevision,
    required String? liveTurnId,
    required int? liveSwipeIndex,
    bool allowNewerRevision = true,
  }) {
    if (liveBranchKey != branchKey) return false;
    if (!allowNewerRevision && liveSessionRevision != sessionRevision) {
      return false;
    }
    if (liveSessionRevision < sessionRevision) return false;
    if (liveTurnId != turnId) return false;
    if (liveSwipeIndex != swipeIndex) return false;
    return true;
  }

  SessionOperation copyWith({
    SessionOperationStatus? status,
    int? attempt,
    DateTime? updatedAt,
    Map<String, Object?>? payload,
    String? errorMessage,
    bool clearError = false,
  }) => SessionOperation(
    id: id,
    sessionId: sessionId,
    kind: kind,
    idempotencyKey: idempotencyKey,
    branchKey: branchKey,
    sessionRevision: sessionRevision,
    turnId: turnId,
    swipeIndex: swipeIndex,
    status: status ?? this.status,
    attempt: attempt ?? this.attempt,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    payload: payload ?? this.payload,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'sessionId': sessionId,
    'kind': kind.id,
    'idempotencyKey': idempotencyKey,
    'branchKey': branchKey,
    'sessionRevision': sessionRevision,
    'turnId': turnId,
    'swipeIndex': swipeIndex,
    'status': status.id,
    'attempt': attempt,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'payload': payload,
    if (errorMessage != null) 'errorMessage': errorMessage,
  };

  static SessionOperation? fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final sessionId = json['sessionId'];
    final kind = SessionOperationKind.fromId(json['kind'] as String?);
    final idempotencyKey = json['idempotencyKey'];
    final branchKey = json['branchKey'];
    final sessionRevision = json['sessionRevision'];
    final turnId = json['turnId'];
    final swipeIndex = json['swipeIndex'];
    final status = SessionOperationStatus.fromId(json['status'] as String?);
    final attempt = json['attempt'];
    final createdAt = DateTime.tryParse((json['createdAt'] as String?) ?? '');
    final updatedAt = DateTime.tryParse((json['updatedAt'] as String?) ?? '');
    if (id is! String ||
        sessionId is! String ||
        kind == null ||
        idempotencyKey is! String ||
        branchKey is! String ||
        sessionRevision is! int ||
        turnId is! String ||
        swipeIndex is! int ||
        status == null ||
        attempt is! int ||
        createdAt == null ||
        updatedAt == null) {
      return null;
    }
    final rawPayload = json['payload'];
    final payload = rawPayload is Map<String, Object?>
        ? Map<String, Object?>.unmodifiable(rawPayload)
        : const <String, Object?>{};
    return SessionOperation(
      id: id,
      sessionId: sessionId,
      kind: kind,
      idempotencyKey: idempotencyKey,
      branchKey: branchKey,
      sessionRevision: sessionRevision,
      turnId: turnId,
      swipeIndex: swipeIndex,
      status: status,
      attempt: attempt,
      createdAt: createdAt.toUtc(),
      updatedAt: updatedAt.toUtc(),
      payload: payload,
      errorMessage: json['errorMessage'] as String?,
    );
  }
}

/// 单个会话的操作日志快照，按会话键持久化在 SQLite 中。
final class SessionOperationLog {
  const SessionOperationLog({
    required this.sessionId,
    this.operations = const [],
  });

  static const maxRetainedOperations = 96;

  final String sessionId;
  final List<SessionOperation> operations;

  SessionOperation? findByIdempotencyKey(String key) {
    for (final item in operations) {
      if (item.idempotencyKey == key) return item;
    }
    return null;
  }

  List<SessionOperation> recoverable() => [
    for (final item in operations)
      if (item.status.isRecoverable) item,
  ];

  SessionOperationLog upsert(SessionOperation operation) {
    final next = <SessionOperation>[
      for (final item in operations)
        if (item.id != operation.id &&
            item.idempotencyKey != operation.idempotencyKey)
          item,
      operation,
    ];
    if (next.length > maxRetainedOperations) {
      // 优先淘汰最早的终态记录，保留所有未完成的待恢复操作。
      final active = [
        for (final item in next)
          if (!item.status.isTerminal) item,
      ];
      final terminal = [
        for (final item in next)
          if (item.status.isTerminal) item,
      ];
      final keepTerminal = (maxRetainedOperations - active.length).clamp(
        0,
        terminal.length,
      );
      final trimmed = [
        ...terminal.skip(terminal.length - keepTerminal),
        ...active,
      ];
      return SessionOperationLog(
        sessionId: sessionId,
        operations: List.unmodifiable(trimmed),
      );
    }
    return SessionOperationLog(
      sessionId: sessionId,
      operations: List.unmodifiable(next),
    );
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'sessionId': sessionId,
    'operations': [for (final item in operations) item.toJson()],
  };

  factory SessionOperationLog.fromJson(
    String fallbackSessionId,
    Map<String, Object?> json,
  ) {
    final sessionId = (json['sessionId'] as String?) ?? fallbackSessionId;
    final raw = json['operations'];
    final list = <SessionOperation>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map<String, Object?>) {
          final parsed = SessionOperation.fromJson(item);
          if (parsed != null) list.add(parsed);
        }
      }
    }
    return SessionOperationLog(
      sessionId: sessionId,
      operations: List.unmodifiable(list),
    );
  }
}
