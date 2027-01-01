// 捕获请求预览的独立会话快照与代次，只用于只读装配和失效判断。
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_image_attachment.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/services/chat_prompt_dry_run.dart';
import 'chat_session_settings_token.dart';

final class ChatPromptPreviewRequest {
  ChatPromptPreviewRequest({
    required this.session,
    required this.settings,
    required this.epoch,
    required this.generationEpoch,
    required this.draftRevision,
    required this.previous,
    this.images = const [],
  }) : dryRun = ChatPromptDryRun(session.macros);
  final ChatSession session;
  final List<ChatImageAttachment> images;
  final ChatSessionSettingsToken settings;
  final int epoch;
  final int generationEpoch;
  final int draftRevision;
  final ChatTurn? previous;
  final ChatPromptDryRun dryRun;
}
