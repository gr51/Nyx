// 投影当前会话的只读变量：会话状态来自选中回复，消息变量按真实消息及 Swipe 读取。
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_session_failure.dart';
import '../../domain/variables/variable_address.dart';
import '../../domain/variables/variable_snapshot.dart';
import '../../domain/variables/variable_values.dart';
import 'chat_display_text.dart';
import 'chat_shared_variable_reader.dart';

typedef ChatCompatibilityVariables = ({
  VariableSnapshot snapshot,
  Map<String, VariableAddress> messageVariables,
});

final class ChatVariableView {
  const ChatVariableView(this.session, this.shared);

  final ChatSession session;
  final ChatSharedVariables shared;

  VariableSnapshot snapshot({String? beforeTurnId}) => VariableSnapshot.fromValues(
    revision: session.revision,
    values: _tables(beforeTurnId: beforeTurnId),
  );

  ChatCompatibilityVariables compatibility(Set<String> keys) {
    final tables = _tables();
    final addresses = <String, VariableAddress>{};
    final stream = session.messageStream;
    final records = {for (final record in stream.messages) record.id: record};
    var bytes = tables.values.fold<int>(0, (total, table) => total + table.byteLength);

    void include(String key, ChatMessageRecord? record) {
      if (!keys.contains(key) || record == null) return;
      final table = _valid(record.selectedVariables);
      if (table == null || bytes + table.byteLength > VariableSnapshot.maxBytes) {
        return;
      }
      final address = VariableAddress.message(
        chatId: session.id,
        messageId: record.id,
        swipeId: record.swipeId,
      );
      addresses[key] = address;
      tables[address] = table;
      bytes += table.byteLength;
    }

    for (final link in stream.turnLinks.reversed) {
      include(ChatDisplayText.replyKey(session.id, link.state.id), records[link.assistantMessageId]);
      include(ChatDisplayText.userKey(session.id, link.state.id), records[link.userMessageId]);
    }
    include(ChatDisplayText.openingKey(session.id), stream.opening);
    return (
      snapshot: VariableSnapshot.fromValues(revision: session.revision, values: tables),
      messageVariables: Map.unmodifiable(addresses),
    );
  }

  Map<VariableAddress, VariableValues> _tables({String? beforeTurnId}) {
    final chat = _valid(session.projectedChatVariables(beforeTurnId: beforeTurnId));
    // For a managed character only the library document is authoritative.
    // A detached card can only supply its own frozen session copy.
    final character = session.character.isLibraryManaged
        ? shared.character
        : _valid(session.detachedCharacterVariables);
    return {
      if (shared.global case final global?) VariableAddress.global(): global,
      if (character != null) VariableAddress.character(session.character.id): character,
      if (chat != null) VariableAddress.chat(session.id): chat,
    };
  }

  static VariableValues? _valid(Map<String, Object?> table) {
    try {
      return VariableValues(table);
    } on ChatSessionFailure {
      // Imported legacy data can exceed a variable table's stricter bounds.
      return null;
    }
  }
}
