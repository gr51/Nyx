// 组合会话读取、存储和生成反馈，分别连接保存与回复重试。
import 'package:material_ui/material_ui.dart';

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
  });

  final ChatViewModel model;
  final VoidCallback onConfigure;
  final VoidCallback? onNewResourceSend;
  final VoidCallback? onChooseCharacter;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (model.characterSelectionError case final error?)
        ListTile(
          title: Text(error),
          trailing: TextButton(
            onPressed: onChooseCharacter,
            child: const Text('选择角色'),
          ),
        ),
      ChatHistoryState(
        loading: model.loading,
        loadFailed: model.loadFailed,
        hasUnreadableRecords: model.hasUnreadableRecords,
        onRetryLoad: model.loadSessions,
      ),
      if (model.currentSession case final session? when session.saveFailed)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: ChatSessionSaveStatus(
            session: session,
            onRetry: () => model.retrySave(session.id),
          ),
        ),
      if (!model.busy && (model.failure != null || model.retryableTurn != null))
        ChatGenerationStatus(
          failure: model.failure,
          onRetry: model.canSend && model.retryableTurn != null
              ? model.retryLast
              : null,
          onConfigure: onConfigure,
          onNewResourceSend: model.canSend ? onNewResourceSend : null,
        ),
    ],
  );
}
