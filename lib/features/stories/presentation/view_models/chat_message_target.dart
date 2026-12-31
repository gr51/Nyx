// 捕获消息身份、正文和操作代次，防止旧菜单修改另一会话或新回复。
import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_turn.dart';
import 'chat_session_settings_token.dart';

final class ChatMessageTarget {
  const ChatMessageTarget({
    required this.session,
    required this.generation,
    required this.part,
    required this.visibility,
    required this.original,
    this.record,
    this.turn,
  });

  final ChatSessionSettingsToken session;
  final int generation;
  final ChatMessagePart part;
  final ChatMessageVisibility visibility;
  final String original;

  /// 连同选中 candidateId 捕获不可变记录；删除重建或同文候选切换都使旧菜单失效。
  final ChatMessageRecord? record;
  final ChatTurn? turn;
}
