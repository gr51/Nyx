// 封装导入器解析后的聊天草稿，由宿主绑定目标角色与导入时间。
import 'dart:async';

import 'package:nyx/features/library/domain/models/character_card.dart';

import 'chat_session_snapshot.dart';

final class ChatImportDraft {
  const ChatImportDraft(this.materialize);

  final FutureOr<ChatSessionSnapshot> Function(CharacterCard character, DateTime now)
  materialize;
}
