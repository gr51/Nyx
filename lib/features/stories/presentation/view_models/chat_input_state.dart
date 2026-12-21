// 定义聊天输入栏、生成状态和运行时权限的不可变值投影。
import 'package:flutter/foundation.dart' show listEquals;

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_plugin_grant.dart';

/// 生成状态和已落盘回合事件，与正文及草稿分开订阅。
typedef ChatGenerationState = ({
  String? sessionId,
  bool busy,
  bool impersonating,
  String? generatingReasoning,
  ChatFailureKind? failure,
  int acceptedTurnSerial,
  String? acceptedTurnId,
  int completedReplySerial,
  String? completedReplyTurnId,
});

/// 会话选择和授权值用于显示，执行操作时仍由 ViewModel 校验。
final class ChatRuntimePermissions {
  ChatRuntimePermissions({
    required this.sessionId,
    required this.settingsEpoch,
    required Iterable<ChatPluginGrant> activePluginGrants,
    required this.canChangeModel,
    required this.canEditMessages,
    required this.canChangeAppearance,
    required this.canChangeOpening,
  }) : activePluginGrants = List.unmodifiable(activePluginGrants);

  final String? sessionId;
  final int? settingsEpoch;
  final List<ChatPluginGrant> activePluginGrants;
  final bool canChangeModel;
  final bool canEditMessages;
  final bool canChangeAppearance;
  final bool canChangeOpening;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatRuntimePermissions &&
          sessionId == other.sessionId &&
          settingsEpoch == other.settingsEpoch &&
          listEquals(activePluginGrants, other.activePluginGrants) &&
          canChangeModel == other.canChangeModel &&
          canEditMessages == other.canEditMessages &&
          canChangeAppearance == other.canChangeAppearance &&
          canChangeOpening == other.canChangeOpening;

  @override
  int get hashCode => Object.hash(
    sessionId,
    settingsEpoch,
    Object.hashAll(activePluginGrants),
    canChangeModel,
    canEditMessages,
    canChangeAppearance,
    canChangeOpening,
  );
}

/// 只保存输入栏使用的值，不持有会话、控制器或可变 ViewModel。
final class ChatInputState {
  const ChatInputState({
    required this.sessionId,
    required this.draft,
    required this.loading,
    required this.loadFailed,
    required this.isCurrentSessionDeleting,
    required this.busy,
    required this.impersonating,
    required this.canSend,
    required this.canContinueLast,
    required this.canImpersonate,
    required this.canPreviewPrompt,
  });

  final String? sessionId;
  final String draft;
  final bool loading;
  final bool loadFailed;
  final bool isCurrentSessionDeleting;
  final bool busy;
  final bool impersonating;

  /// 沿用 ViewModel 的发送许可；提交时仍由发送入口校验正文。
  final bool canSend;
  final bool canContinueLast;
  final bool canImpersonate;
  final bool canPreviewPrompt;

  bool get ready => !loading && !loadFailed;

  /// A narrow projection for transcript composition, excluding draft-only churn.
  ChatDisplayState get display => ChatDisplayState(
    sessionId: sessionId,
    loading: loading,
    loadFailed: loadFailed,
    busy: busy,
    impersonating: impersonating,
    canContinueLast: canContinueLast,
    canImpersonate: canImpersonate,
    canPreviewPrompt: canPreviewPrompt,
  );

  /// 没有当前会话时无处发送，输入栏随空状态一起禁用。
  bool get inputEnabled =>
      ready && sessionId != null && !isCurrentSessionDeleting;
  bool get canStop => busy;

  /// 输入区只订阅权限投影，草稿和菜单能力变化不重建编辑器或消息舞台。
  ChatInputControls get controls => ChatInputControls(
    inputEnabled: inputEnabled,
    canSend: canSend,
    canStop: canStop,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatInputState &&
          sessionId == other.sessionId &&
          draft == other.draft &&
          loading == other.loading &&
          loadFailed == other.loadFailed &&
          isCurrentSessionDeleting == other.isCurrentSessionDeleting &&
          busy == other.busy &&
          impersonating == other.impersonating &&
          canSend == other.canSend &&
          canContinueLast == other.canContinueLast &&
          canImpersonate == other.canImpersonate &&
          canPreviewPrompt == other.canPreviewPrompt;

  @override
  int get hashCode => Object.hash(
    sessionId,
    draft,
    loading,
    loadFailed,
    isCurrentSessionDeleting,
    busy,
    impersonating,
    canSend,
    canContinueLast,
    canImpersonate,
    canPreviewPrompt,
  );
}

/// Transcript and toolbar state without draft text or input-only permissions.
final class ChatDisplayState {
  const ChatDisplayState({
    required this.sessionId,
    required this.loading,
    required this.loadFailed,
    required this.busy,
    required this.impersonating,
    required this.canContinueLast,
    required this.canImpersonate,
    required this.canPreviewPrompt,
  });

  final String? sessionId;
  final bool loading;
  final bool loadFailed;
  final bool busy;
  final bool impersonating;
  final bool canContinueLast;
  final bool canImpersonate;
  final bool canPreviewPrompt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatDisplayState &&
          sessionId == other.sessionId &&
          loading == other.loading &&
          loadFailed == other.loadFailed &&
          busy == other.busy &&
          impersonating == other.impersonating &&
          canContinueLast == other.canContinueLast &&
          canImpersonate == other.canImpersonate &&
          canPreviewPrompt == other.canPreviewPrompt;

  @override
  int get hashCode => Object.hash(
    sessionId,
    loading,
    loadFailed,
    busy,
    impersonating,
    canContinueLast,
    canImpersonate,
    canPreviewPrompt,
  );
}

/// 普通输入栏、展开编辑器和舞台回复区共用的最小权限值。
final class ChatInputControls {
  const ChatInputControls({
    required this.inputEnabled,
    required this.canSend,
    required this.canStop,
  });

  final bool inputEnabled;
  final bool canSend;
  final bool canStop;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatInputControls &&
          inputEnabled == other.inputEnabled &&
          canSend == other.canSend &&
          canStop == other.canStop;

  @override
  int get hashCode => Object.hash(inputEnabled, canSend, canStop);
}
