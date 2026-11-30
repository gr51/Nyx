// 保存消息编辑的原文与身份快照，区分过期、校验、正则和落盘结果。
import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_turn.dart';
import 'chat_session_settings_token.dart';

enum ChatMessageEditResult {
  saved,
  unchanged,
  invalid,
  stale,
  regexFailed,
  saveFailed,
}

final class ChatMessageEdit {
  const ChatMessageEdit({
    required this.settings,
    required this.generation,
    required this.part,
    required this.original,
    this.record,
    this.turn,
  });

  final ChatSessionSettingsToken settings;
  final int generation;
  final ChatMessagePart part;
  final String original;
  final ChatMessageRecord? record;
  final ChatTurn? turn;
}
