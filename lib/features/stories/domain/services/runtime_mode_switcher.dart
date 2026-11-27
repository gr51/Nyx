// 提供会话运行模式静态检查推荐器与带检查点回滚保证的生命周期切换器。
import 'package:nyx/features/stories/domain/models/chat_runtime_mode.dart';

enum RuntimeLifecyclePhase { freeze, commit, destroy, rebuild, rollback }

abstract final class RuntimeModeRecommender {
  /// 仅做静态检查，绝不执行任何导入代码；始终要求用户显式确认切换。
  static RuntimeModeRecommendation inspect({
    Iterable<String> activeStExtensions = const [],
    bool hasCardScripts = false,
    Iterable<String> cardScriptMarkers = const [],
  }) {
    final detectedExtensions = <String>[];
    final seen = <String>{};
    for (final id in activeStExtensions) {
      final normalized = id.trim();
      if (normalized.isNotEmpty && seen.add(normalized)) {
        detectedExtensions.add(normalized);
      }
    }

    final detectedMarkers = cardScriptMarkers.any(
      (marker) => marker.trim().isNotEmpty,
    );
    final detectedScripts = hasCardScripts || detectedMarkers;

    final reasons = <String>[];
    if (detectedExtensions.isNotEmpty) {
      reasons.add(
        '检测到 ${detectedExtensions.length} 个酒馆前端扩展（${detectedExtensions.join('、')}），需在兼容模式中运行',
      );
    }
    if (detectedScripts) {
      reasons.add('检测到角色卡内嵌脚本标记，建议在隔离的兼容模式中确认后启用');
    }

    final shouldUseCompatibility =
        detectedExtensions.isNotEmpty || detectedScripts;
    if (!shouldUseCompatibility) {
      reasons.add('未检测到酒馆前端扩展或角色卡脚本，保持原生运行模式');
    }

    return RuntimeModeRecommendation(
      recommendedMode: shouldUseCompatibility
          ? ChatRuntimeMode.compatibility
          : ChatRuntimeMode.native,
      reasons: reasons,
      requiresUserConfirmation: true,
      detectedStExtensions: detectedExtensions,
      detectedCardScripts: detectedScripts,
    );
  }
}

final class RuntimeSwitchState {
  RuntimeSwitchState({
    required this.sessionId,
    required this.activeMode,
    required this.sessionRevision,
    List<String> enabledStExtensionIds = const [],
    List<String> activeStExtensionIds = const [],
    List<String> pausedStExtensionIds = const [],
    List<String> preservedNativePluginIds = const [],
    this.lastCheckpoint,
  }) : enabledStExtensionIds = _dedupe(enabledStExtensionIds),
       activeStExtensionIds = _dedupe(activeStExtensionIds),
       pausedStExtensionIds = _dedupe(pausedStExtensionIds),
       preservedNativePluginIds = _dedupe(preservedNativePluginIds) {
    if (sessionId.isEmpty) {
      throw const FormatException('sessionId 不能为空');
    }
    if (sessionRevision < 0) {
      throw RangeError.value(sessionRevision, 'sessionRevision', '不能小于 0');
    }
  }

  factory RuntimeSwitchState.fromJson(Map<String, Object?> json) {
    final sessionId = json['sessionId'];
    final activeModeName = json['activeMode'];
    final sessionRevision = json['sessionRevision'];
    final enabled = json['enabledStExtensionIds'];
    final active = json['activeStExtensionIds'];
    final paused = json['pausedStExtensionIds'];
    final preserved = json['preservedNativePluginIds'];
    final checkpointJson = json['lastCheckpoint'];

    if (sessionId is! String ||
        sessionId.isEmpty ||
        activeModeName is! String ||
        sessionRevision is! int ||
        sessionRevision < 0 ||
        enabled is! List ||
        active is! List ||
        paused is! List ||
        preserved is! List) {
      throw const FormatException('运行态持久化快照无效');
    }

    RuntimeSwitchCheckpoint? checkpoint;
    if (checkpointJson != null) {
      if (checkpointJson is! Map<String, Object?>) {
        throw const FormatException('运行态检查点格式无效');
      }
      checkpoint = RuntimeSwitchCheckpoint.fromJson(checkpointJson);
    }

    return RuntimeSwitchState(
      sessionId: sessionId,
      activeMode: ChatRuntimeMode.values.byName(activeModeName),
      sessionRevision: sessionRevision,
      enabledStExtensionIds: _castStrings(enabled),
      activeStExtensionIds: _castStrings(active),
      pausedStExtensionIds: _castStrings(paused),
      preservedNativePluginIds: _castStrings(preserved),
      lastCheckpoint: checkpoint,
    );
  }

  final String sessionId;
  final ChatRuntimeMode activeMode;
  final int sessionRevision;
  final List<String> enabledStExtensionIds;
  final List<String> activeStExtensionIds;
  final List<String> pausedStExtensionIds;
  final List<String> preservedNativePluginIds;
  final RuntimeSwitchCheckpoint? lastCheckpoint;

  RuntimeSwitchState copyWith({
    ChatRuntimeMode? activeMode,
    int? sessionRevision,
    List<String>? enabledStExtensionIds,
    List<String>? activeStExtensionIds,
    List<String>? pausedStExtensionIds,
    List<String>? preservedNativePluginIds,
    RuntimeSwitchCheckpoint? lastCheckpoint,
  }) => RuntimeSwitchState(
    sessionId: sessionId,
    activeMode: activeMode ?? this.activeMode,
    sessionRevision: sessionRevision ?? this.sessionRevision,
    enabledStExtensionIds: enabledStExtensionIds ?? this.enabledStExtensionIds,
    activeStExtensionIds: activeStExtensionIds ?? this.activeStExtensionIds,
    pausedStExtensionIds: pausedStExtensionIds ?? this.pausedStExtensionIds,
    preservedNativePluginIds:
        preservedNativePluginIds ?? this.preservedNativePluginIds,
    lastCheckpoint: lastCheckpoint ?? this.lastCheckpoint,
  );

  Map<String, Object?> toJson() => {
    'sessionId': sessionId,
    'activeMode': activeMode.name,
    'sessionRevision': sessionRevision,
    'enabledStExtensionIds': enabledStExtensionIds,
    'activeStExtensionIds': activeStExtensionIds,
    'pausedStExtensionIds': pausedStExtensionIds,
    'preservedNativePluginIds': preservedNativePluginIds,
    'lastCheckpoint': lastCheckpoint?.toJson(),
  };

  static List<String> _dedupe(List<String> input) {
    final seen = <String>{};
    final result = <String>[];
    for (final item in input) {
      final trimmed = item.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return List.unmodifiable(result);
  }

  static List<String> _castStrings(List<Object?> raw) {
    final result = <String>[];
    for (final item in raw) {
      if (item is! String) {
        throw const FormatException('运行态列表项必须为字符串');
      }
      result.add(item);
    }
    return result;
  }
}

abstract interface class RuntimeSwitchAdapter {
  Future<void> freeze(RuntimeSwitchState currentState);

  Future<void> commit(
    RuntimeSwitchCheckpoint checkpoint,
    RuntimeSwitchState nextState,
  );

  Future<void> destroy(ChatRuntimeMode mode, RuntimeSwitchState currentState);

  Future<void> rebuild(
    ChatRuntimeMode targetMode,
    RuntimeSwitchState targetState,
  );

  Future<void> rollback(
    RuntimeSwitchCheckpoint checkpoint,
    RuntimeSwitchState restoredState,
  );
}

final class InMemoryRuntimeSwitchAdapter implements RuntimeSwitchAdapter {
  InMemoryRuntimeSwitchAdapter({
    this.onFreeze,
    this.onCommit,
    this.onDestroy,
    this.onRebuild,
    this.onRollback,
    this.onPhase,
  });

  final Future<void> Function(RuntimeSwitchState currentState)? onFreeze;
  final Future<void> Function(
    RuntimeSwitchCheckpoint checkpoint,
    RuntimeSwitchState nextState,
  )?
  onCommit;
  final Future<void> Function(
    ChatRuntimeMode mode,
    RuntimeSwitchState currentState,
  )?
  onDestroy;
  final Future<void> Function(
    ChatRuntimeMode targetMode,
    RuntimeSwitchState targetState,
  )?
  onRebuild;
  final Future<void> Function(
    RuntimeSwitchCheckpoint checkpoint,
    RuntimeSwitchState restoredState,
  )?
  onRollback;
  final void Function(RuntimeLifecyclePhase phase)? onPhase;

  final List<RuntimeLifecyclePhase> phaseHistory = [];

  void _record(RuntimeLifecyclePhase phase) {
    phaseHistory.add(phase);
    onPhase?.call(phase);
  }

  @override
  Future<void> freeze(RuntimeSwitchState currentState) async {
    _record(RuntimeLifecyclePhase.freeze);
    if (onFreeze != null) {
      await onFreeze!(currentState);
    }
  }

  @override
  Future<void> commit(
    RuntimeSwitchCheckpoint checkpoint,
    RuntimeSwitchState nextState,
  ) async {
    _record(RuntimeLifecyclePhase.commit);
    if (onCommit != null) {
      await onCommit!(checkpoint, nextState);
    }
  }

  @override
  Future<void> destroy(
    ChatRuntimeMode mode,
    RuntimeSwitchState currentState,
  ) async {
    _record(RuntimeLifecyclePhase.destroy);
    if (onDestroy != null) {
      await onDestroy!(mode, currentState);
    }
  }

  @override
  Future<void> rebuild(
    ChatRuntimeMode targetMode,
    RuntimeSwitchState targetState,
  ) async {
    _record(RuntimeLifecyclePhase.rebuild);
    if (onRebuild != null) {
      await onRebuild!(targetMode, targetState);
    }
  }

  @override
  Future<void> rollback(
    RuntimeSwitchCheckpoint checkpoint,
    RuntimeSwitchState restoredState,
  ) async {
    _record(RuntimeLifecyclePhase.rollback);
    if (onRollback != null) {
      await onRollback!(checkpoint, restoredState);
    }
  }
}

final class RuntimeModeSwitcher {
  RuntimeModeSwitcher({
    required RuntimeSwitchState initialState,
    RuntimeSwitchAdapter? adapter,
    DateTime Function()? now,
  }) : _state = initialState,
       _adapter = adapter ?? InMemoryRuntimeSwitchAdapter(),
       _now = now ?? (() => DateTime.now().toUtc());

  factory RuntimeModeSwitcher.coldRestore(
    Map<String, Object?> persistedJson, {
    RuntimeSwitchAdapter? adapter,
    DateTime Function()? now,
  }) {
    final restored = RuntimeSwitchState.fromJson(persistedJson);
    return RuntimeModeSwitcher(
      initialState: restored,
      adapter: adapter,
      now: now,
    );
  }

  factory RuntimeModeSwitcher.coldRestoreFromCheckpoint(
    RuntimeSwitchCheckpoint checkpoint, {
    List<String>? enabledStExtensionIds,
    RuntimeSwitchAdapter? adapter,
    DateTime Function()? now,
  }) {
    final enabled = enabledStExtensionIds ?? checkpoint.pausedStExtensionIds;
    final inCompatibility =
        checkpoint.toMode == ChatRuntimeMode.compatibility;
    final restored = RuntimeSwitchState(
      sessionId: checkpoint.sessionId,
      activeMode: checkpoint.toMode,
      sessionRevision: checkpoint.sessionRevision,
      enabledStExtensionIds: enabled,
      activeStExtensionIds: inCompatibility ? enabled : const [],
      pausedStExtensionIds: inCompatibility
          ? const []
          : checkpoint.pausedStExtensionIds,
      preservedNativePluginIds: checkpoint.preservedNativePluginIds,
      lastCheckpoint: checkpoint,
    );
    return RuntimeModeSwitcher(
      initialState: restored,
      adapter: adapter,
      now: now,
    );
  }

  RuntimeSwitchState _state;
  final RuntimeSwitchAdapter _adapter;
  final DateTime Function() _now;
  bool _switching = false;

  RuntimeSwitchState get state => _state;

  Future<RuntimeSwitchResult> switchTo(
    ChatRuntimeMode targetMode, {
    bool isGenerating = false,
    bool generationSettled = false,
  }) async {
    if (_switching) {
      return RuntimeSwitchResult(
        succeeded: false,
        activeMode: _state.activeMode,
        checkpoint: _state.lastCheckpoint,
        failureReason: '运行模式切换正在进行中',
      );
    }

    if (isGenerating && !generationSettled) {
      return RuntimeSwitchResult(
        succeeded: false,
        activeMode: _state.activeMode,
        checkpoint: _state.lastCheckpoint,
        failureReason: '当前正在生成回复，请先保存或取消生成后再切换运行模式',
      );
    }

    if (_state.activeMode == targetMode) {
      return RuntimeSwitchResult(
        succeeded: true,
        activeMode: _state.activeMode,
        checkpoint: _state.lastCheckpoint,
      );
    }

    _switching = true;
    final previousState = _state;
    final fromMode = previousState.activeMode;

    final List<String> pausedStIds;
    final List<String> activeStIds;
    if (fromMode == ChatRuntimeMode.compatibility &&
        targetMode == ChatRuntimeMode.native) {
      // 切回原生模式时暂停 ST 扩展，但保留用户的启用意图以便切回时恢复。
      pausedStIds = previousState.enabledStExtensionIds.isNotEmpty
          ? previousState.enabledStExtensionIds
          : previousState.activeStExtensionIds;
      activeStIds = const [];
    } else {
      // 切入兼容模式时恢复此前暂停或已启用的 ST 扩展。
      pausedStIds = const [];
      activeStIds = previousState.pausedStExtensionIds.isNotEmpty
          ? previousState.pausedStExtensionIds
          : previousState.enabledStExtensionIds;
    }

    final preservedNativeIds = previousState.preservedNativePluginIds;
    final nextRevision = previousState.sessionRevision + 1;
    final checkpoint = RuntimeSwitchCheckpoint(
      sessionId: previousState.sessionId,
      fromMode: fromMode,
      toMode: targetMode,
      sessionRevision: nextRevision,
      pausedStExtensionIds: pausedStIds,
      preservedNativePluginIds: preservedNativeIds,
      createdAt: _now().toUtc(),
    );

    final nextState = RuntimeSwitchState(
      sessionId: previousState.sessionId,
      activeMode: targetMode,
      sessionRevision: nextRevision,
      enabledStExtensionIds: previousState.enabledStExtensionIds.isNotEmpty
          ? previousState.enabledStExtensionIds
          : (pausedStIds.isNotEmpty ? pausedStIds : activeStIds),
      activeStExtensionIds: activeStIds,
      pausedStExtensionIds: pausedStIds,
      preservedNativePluginIds: preservedNativeIds,
      lastCheckpoint: checkpoint,
    );

    try {
      // 1. freeze
      try {
        await _adapter.freeze(previousState);
      } catch (error) {
        return RuntimeSwitchResult(
          succeeded: false,
          activeMode: fromMode,
          checkpoint: previousState.lastCheckpoint,
          failureReason: '冻结当前运行态失败: $error',
        );
      }

      // 2. commit (保存失败时停留在旧模式，不销毁旧运行态)
      try {
        await _adapter.commit(checkpoint, nextState);
      } catch (error) {
        return RuntimeSwitchResult(
          succeeded: false,
          activeMode: fromMode,
          checkpoint: checkpoint,
          failureReason: '提交运行模式检查点失败: $error',
        );
      }

      // 3. destroy -> 4. rebuild (启动失败时回滚到旧模式，保证数据零丢失)
      try {
        await _adapter.destroy(fromMode, previousState);
        await _adapter.rebuild(targetMode, nextState);
      } catch (error) {
        try {
          await _adapter.rollback(checkpoint, previousState);
        } catch (rollbackError) {
          return RuntimeSwitchResult(
            succeeded: false,
            activeMode: fromMode,
            checkpoint: checkpoint,
            failureReason: '目标运行态启动失败，且旧运行态恢复失败: $rollbackError',
          );
        }
        _state = previousState;
        return RuntimeSwitchResult(
          succeeded: false,
          activeMode: fromMode,
          checkpoint: checkpoint,
          failureReason: '目标运行态启动失败并已回滚: $error',
          rolledBack: true,
        );
      }

      _state = nextState;
      return RuntimeSwitchResult(
        succeeded: true,
        activeMode: targetMode,
        checkpoint: checkpoint,
      );
    } finally {
      _switching = false;
    }
  }
}
