// 隔离 JSONL 选择导入与快照导出的格式和平台实现。
import 'package:nyx/features/library/domain/models/character_card.dart';
import '../models/chat_session_snapshot.dart';
import '../models/chat_transfer_failure.dart';

abstract interface class ChatTransferRepository {
  Future<ChatSessionSnapshot?> pick(CharacterCard character);
  Future<ChatTransferResult> export(ChatSessionSnapshot snapshot, {
    required String userName, required bool Function() canSave});
}

/// 将导入器租约保留到新会话获准写入。
abstract interface class ChatImportSelectionRepository
    implements ChatTransferRepository {
  Future<ChatImportSelection?> pickImport(CharacterCard character);
}

typedef ChatImportSelection = ({
  ChatSessionSnapshot snapshot,
  bool Function() isCurrent,
});
