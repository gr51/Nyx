// 定义可信消息视图的数据来源，区分候选缺省状态、公开回退值和内部归档。
import '../../models/chat_message.dart';
import '../../models/chat_message_record.dart';
import '../../models/chat_message_stream.dart';
import '../../models/chat_opaque_data.dart';
import 'message_api_failure.dart';

enum MessageApiSwipeInfoPresence { absent, explicitNull, value }

/// Capture presence from the original v17/JSONL fields before normalization.
/// [envelopeExtra] is the message's own public `extra`. Never pass the raw row,
/// the archive in `record.extra` or reserved storage keys extracted from a
/// script map. `record.swipeInfo` contains only public candidate maps. An empty
/// value is still present. JSONL `is_system` maps to `hidden`, independently of
/// the selected narrator marker; map `is_user` to the user role.
/// Never infer absent/null from the frozen model's normalized empty maps. The
/// v17 document owner must persist this distinction, or supply no view source.
final class MessageApiViewMetadata {
  MessageApiViewMetadata({required Map<String, Object?> envelopeExtra,
    required List<MessageApiSwipeInfoPresence> swipeInfoPresence})
    : envelopeExtra = ChatOpaqueData.freeze(envelopeExtra),
      swipeInfoPresence = List.unmodifiable(swipeInfoPresence);

  final Map<String, Object?> envelopeExtra;
  final List<MessageApiSwipeInfoPresence> swipeInfoPresence;

  Map<String, Object?> extraAt(ChatMessageRecord record, int index) =>
      swipeInfoPresence[index] == MessageApiSwipeInfoPresence.value
          ? record.swipeInfo[index] : envelopeExtra;

  ChatMessageRole publicRole(ChatMessageRecord record) =>
      messageApiPublicRole(record.role, extraAt(record, record.swipeId));
}

ChatMessageRole messageApiPublicRole(ChatMessageRole stored, Map<String, Object?> extra) {
  if (stored == ChatMessageRole.user) {
    return ChatMessageRole.user;
  }
  return extra['type'] == 'narrator' ? ChatMessageRole.system : ChatMessageRole.assistant;
}

/// Same revision and full candidate set as the stream; never supply a UI swipe
/// window. If migration lost presence or the owner cannot supply all candidates
/// (up to 128), the snapshot must report the source as unavailable.
/// This is projection/provenance state, not a parallel message store. The v17
/// owner must also provide full-capacity records; an assertion cannot enlarge
/// the frozen v16 model, and the planner refuses writes exceeding its capacity.
final class MessageApiViewSource {
  MessageApiViewSource(Map<String, MessageApiViewMetadata> byStableId, {
    required this.completeCandidateSet,
  })
    : byStableId = Map.unmodifiable(byStableId);

  final Map<String, MessageApiViewMetadata> byStableId;
  /// An explicit host assertion, not inferred from the frozen model's length.
  final bool completeCandidateSet;
  static const maxSwipes = 128;

  MessageApiViewMetadata forRecord(ChatMessageRecord record) {
    final metadata = byStableId[record.id];
    if (!completeCandidateSet || metadata == null ||
        metadata.swipeInfoPresence.length != record.swipes.length ||
        record.swipes.length > maxSwipes) {
      messageApiFail(MessageApiError.unavailable);
    }
    for (final (index, presence) in metadata.swipeInfoPresence.indexed) {
      if (presence != MessageApiSwipeInfoPresence.value && record.swipeInfo[index].isNotEmpty) {
        messageApiFail(MessageApiError.unavailable);
      }
    }
    return metadata;
  }

  void check(ChatMessageStream stream) {
    if (!completeCandidateSet || byStableId.length != stream.messages.length) {
      messageApiFail(MessageApiError.unavailable);
    }
    for (final record in stream.messages) {
      forRecord(record);
    }
    ChatOpaqueData.checkTotal(byStableId.values.map((metadata) => metadata.envelopeExtra));
  }
}
