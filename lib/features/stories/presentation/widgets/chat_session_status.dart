// 组合会话读取、存储和生成反馈，分别连接保存与回复重试。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

import '../../domain/models/chat_failure.dart';
import '../view_models/chat_view_model.dart';
import 'chat_generation_status.dart';
import 'chat_history_state.dart';
import 'chat_session_save_status.dart';
import 'nyx_streaming_indicator.dart';

class ChatSessionStatus extends StatelessWidget {
  const ChatSessionStatus({
    super.key,
    required this.model,
    required this.onConfigure,
    this.onNewResourceSend,
    this.onChooseCharacter,
    this.suppressNotConfigured = false,
  });

  final ChatViewModel model;
  final VoidCallback onConfigure;
  final VoidCallback? onNewResourceSend;
  final VoidCallback? onChooseCharacter;
  final bool suppressNotConfigured;

  @override
  Widget build(BuildContext context) {
    final characterError = model.characterSelectionError;
    final hasHistoryState =
        model.loading || model.loadFailed || model.hasUnreadableRecords;
    final failedSession = model.currentSession?.saveFailed == true
        ? model.currentSession
        : null;
    final staleNotConfigured =
        suppressNotConfigured && model.failure == ChatFailureKind.notConfigured;
    final visibleFailure = staleNotConfigured ? null : model.failure;
    final showPreparing = model.preparingReply || model.impersonating;
    final hasGenerationStatus =
        !model.busy &&
        (visibleFailure != null ||
            (!staleNotConfigured && model.showRetryableStatus));
    if (characterError == null &&
        !hasHistoryState &&
        failedSession == null &&
        !showPreparing &&
        !hasGenerationStatus) {
      return const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (characterError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
            child: NyxStatusBanner(
              message: characterError,
              tone: NyxStatusTone.error,
              actions: [
                TextButton(
                  onPressed: onChooseCharacter,
                  style: nyxBannerActionStyle(context),
                  child: const Text('选择角色'),
                ),
              ],
            ),
          ),
        if (hasHistoryState)
          ChatHistoryState(
            loading: model.loading,
            loadFailed: model.loadFailed,
            hasUnreadableRecords: model.hasUnreadableRecords,
            onRetryLoad: model.loadSessions,
          ),
        if (failedSession != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: ChatSessionSaveStatus(
              session: failedSession,
              onRetry: () => model.retrySave(failedSession.id),
            ),
          ),
        if (showPreparing)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
            child: Center(
              child: NyxStreamingIndicator(
                label: model.impersonating ? '正在代写输入' : '正在准备请求',
                showElapsed: true,
              ),
            ),
          ),
        if (hasGenerationStatus)
          ChatGenerationStatus(
            failure: visibleFailure,
            onRetry: model.canSend && model.retryableTurn != null
                ? model.retryLast
                : null,
            onConfigure: onConfigure,
            onNewResourceSend: model.canSend ? onNewResourceSend : null,
            onDismiss: model.dismissGenerationStatus,
          ),
      ],
    );
  }
}
