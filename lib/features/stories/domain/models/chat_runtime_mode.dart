// 定义聊天会话运行模式、切换建议、检查点与切换结果领域模型。
enum ChatRuntimeMode { native, compatibility }

final class RuntimeModeRecommendation {
  RuntimeModeRecommendation({
    required this.recommendedMode,
    required List<String> reasons,
    required this.requiresUserConfirmation,
    required List<String> detectedStExtensions,
    required this.detectedCardScripts,
  }) : reasons = List.unmodifiable(reasons),
       detectedStExtensions = List.unmodifiable(detectedStExtensions);

  final ChatRuntimeMode recommendedMode;
  final List<String> reasons;
  final bool requiresUserConfirmation;
  final List<String> detectedStExtensions;
  final bool detectedCardScripts;

  @override
  bool operator ==(Object other) =>
      other is RuntimeModeRecommendation &&
      other.recommendedMode == recommendedMode &&
      other.requiresUserConfirmation == requiresUserConfirmation &&
      other.detectedCardScripts == detectedCardScripts &&
      _listEquals(other.reasons, reasons) &&
      _listEquals(other.detectedStExtensions, detectedStExtensions);

  @override
  int get hashCode => Object.hash(
    recommendedMode,
    requiresUserConfirmation,
    detectedCardScripts,
    Object.hashAll(reasons),
    Object.hashAll(detectedStExtensions),
  );
}

final class RuntimeSwitchCheckpoint {
  RuntimeSwitchCheckpoint({
    required this.sessionId,
    required this.fromMode,
    required this.toMode,
    required this.sessionRevision,
    required List<String> pausedStExtensionIds,
    required List<String> preservedNativePluginIds,
    required this.createdAt,
  }) : pausedStExtensionIds = List.unmodifiable(pausedStExtensionIds),
       preservedNativePluginIds = List.unmodifiable(preservedNativePluginIds);

  factory RuntimeSwitchCheckpoint.fromJson(Map<String, Object?> json) {
    final sessionId = json['sessionId'];
    final fromModeName = json['fromMode'];
    final toModeName = json['toMode'];
    final sessionRevision = json['sessionRevision'];
    final paused = json['pausedStExtensionIds'];
    final preserved = json['preservedNativePluginIds'];
    final createdAtRaw = json['createdAt'];
    if (sessionId is! String ||
        sessionId.isEmpty ||
        fromModeName is! String ||
        toModeName is! String ||
        sessionRevision is! int ||
        sessionRevision < 0 ||
        paused is! List ||
        preserved is! List ||
        createdAtRaw is! String) {
      throw const FormatException('运行模式检查点格式无效');
    }
    final fromMode = ChatRuntimeMode.values.byName(fromModeName);
    final toMode = ChatRuntimeMode.values.byName(toModeName);
    return RuntimeSwitchCheckpoint(
      sessionId: sessionId,
      fromMode: fromMode,
      toMode: toMode,
      sessionRevision: sessionRevision,
      pausedStExtensionIds: _stringList(paused),
      preservedNativePluginIds: _stringList(preserved),
      createdAt: DateTime.parse(createdAtRaw).toUtc(),
    );
  }

  final String sessionId;
  final ChatRuntimeMode fromMode;
  final ChatRuntimeMode toMode;
  final int sessionRevision;
  final List<String> pausedStExtensionIds;
  final List<String> preservedNativePluginIds;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
    'sessionId': sessionId,
    'fromMode': fromMode.name,
    'toMode': toMode.name,
    'sessionRevision': sessionRevision,
    'pausedStExtensionIds': pausedStExtensionIds,
    'preservedNativePluginIds': preservedNativePluginIds,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is RuntimeSwitchCheckpoint &&
      other.sessionId == sessionId &&
      other.fromMode == fromMode &&
      other.toMode == toMode &&
      other.sessionRevision == sessionRevision &&
      other.createdAt.toUtc() == createdAt.toUtc() &&
      _listEquals(other.pausedStExtensionIds, pausedStExtensionIds) &&
      _listEquals(other.preservedNativePluginIds, preservedNativePluginIds);

  @override
  int get hashCode => Object.hash(
    sessionId,
    fromMode,
    toMode,
    sessionRevision,
    createdAt.toUtc(),
    Object.hashAll(pausedStExtensionIds),
    Object.hashAll(preservedNativePluginIds),
  );
}

final class RuntimeSwitchResult {
  const RuntimeSwitchResult({
    required this.succeeded,
    required this.activeMode,
    this.checkpoint,
    this.failureReason,
    this.rolledBack = false,
  });

  final bool succeeded;
  final ChatRuntimeMode activeMode;
  final RuntimeSwitchCheckpoint? checkpoint;
  final String? failureReason;
  final bool rolledBack;

  @override
  bool operator ==(Object other) =>
      other is RuntimeSwitchResult &&
      other.succeeded == succeeded &&
      other.activeMode == activeMode &&
      other.checkpoint == checkpoint &&
      other.failureReason == failureReason &&
      other.rolledBack == rolledBack;

  @override
  int get hashCode => Object.hash(
    succeeded,
    activeMode,
    checkpoint,
    failureReason,
    rolledBack,
  );
}

List<String> _stringList(List<Object?> raw) {
  final result = <String>[];
  for (final item in raw) {
    if (item is! String || item.isEmpty) {
      throw const FormatException('运行模式检查点包含无效插件标识');
    }
    result.add(item);
  }
  return result;
}

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
