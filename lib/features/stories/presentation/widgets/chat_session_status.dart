// 组合会话读取、存储和生成反馈，分别连接保存与回复重试。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/chat_failure.dart';
import '../view_models/chat_view_model.dart';
import 'chat_generation_status.dart';
import 'chat_history_state.dart';
import 'chat_session_save_status.dart';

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
    final hasGenerationStatus =
        !model.busy &&
        (visibleFailure != null ||
            (!staleNotConfigured && model.retryableTurn != null));
    if (characterError == null &&
        !hasHistoryState &&
        failedSession == null &&
        !hasGenerationStatus) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (characterError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.22 : 0.38,
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: theme.colorScheme.error.withValues(alpha: 0.28),
                  width: 0.75,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          characterError,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: onChooseCharacter,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('选择角色'),
                    ),
                  ],
                ),
              ),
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
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: ChatSessionSaveStatus(
              session: failedSession,
              onRetry: () => model.retrySave(failedSession.id),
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
          ),
      ],
    );
  }
}
