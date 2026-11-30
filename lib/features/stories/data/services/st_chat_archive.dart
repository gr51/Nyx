// 封装 JSONL 原文归档及可编辑的线格式状态，区分归档与用户数据。
import '../../domain/models/chat_transfer_failure.dart';
import '../../domain/services/st_chat_archive_identity.dart';

/// Transitional storage only. External callers must not be able to supply
/// internal record/session IDs.
abstract final class StChatArchive {
  static const key = StChatArchiveIdentity.key;

  static Map<String, Object?> payload(Map<String, Object?> fields, {
    String? name, String? createdAt,
  }) => {
    'version': StChatArchiveIdentity.version,
    'fields': fields, 'name': ?name, 'createdAt': ?createdAt,
  };

  static String messageId(Map<String, Object?> archive) =>
      StChatArchiveIdentity.messageId(archive);
  static String sessionId(Map<String, Object?> archive) =>
      StChatArchiveIdentity.sessionId(archive);

  static Map<String, Object?>? message(String id, Map<String, Object?> extra) =>
      StChatArchiveIdentity.message(id, extra);
  static Map<String, Object?>? header(String id, Map<String, Object?> metadata) =>
      StChatArchiveIdentity.header(id, metadata);

  static ({String id, Map<String, Object?> extra})? rebindMessage(
    String id,
    Map<String, Object?> extra,
  ) => StChatArchiveIdentity.rebindMessage(id, extra);

  /// 返回已校验归档的候选来源 ID，供本地位置映射使用。
  static String candidateOrigin(String id, Map<String, Object?> archive) =>
      StChatArchiveIdentity.candidateOrigin(id, archive);

  /// Wire-state overrides only; raw source fields remain bound to the ID.
  /// Public adapters must first prove the source archive against the message ID.
  static Map<String, Object?> withExtraState(Map<String, Object?> archive,
      String state) {
    if (!const {'object', 'null', 'absent'}.contains(state)) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    return {...archive, 'extraState': state};
  }

  static bool isFreshCandidateId(String id) =>
      StChatArchiveIdentity.isFreshCandidateId(id);

  /// 源候选使用归档槽，追加候选使用稳定 ID，避免同槽替换继承旧编辑。
  static Map<String, Object?> withSwipeInfoState(
    Map<String, Object?> archive,
    int sourceIndex,
    String state, {
    String? appendedCandidateId,
    List<String> currentCandidateIds = const [],
  }) {
    if (sourceIndex < 0 || sourceIndex >= 128 ||
        !const {'object', 'null', 'absent'}.contains(state) ||
        (appendedCandidateId != null && !isFreshCandidateId(appendedCandidateId))) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    final current = archive['swipeInfoState'];
    final edits = <String, Object?>{
      if (current is Map<String, Object?>)
        for (final entry in current.entries)
          if (!isFreshCandidateId(entry.key) || currentCandidateIds.contains(entry.key))
            entry.key: entry.value,
      appendedCandidateId ?? '$sourceIndex': state,
    };
    return {...archive, 'swipeInfoState': edits};
  }
}
