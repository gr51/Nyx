// 定义独立持久化消息，保存稳定身份、角色、候选正文及每个候选的不透明数据。
import 'chat_candidate_identity.dart';
import 'chat_message.dart';
import 'chat_message_part.dart';
import 'chat_opaque_data.dart';
import 'chat_session_failure.dart';

final class ChatMessageRecord {
  ChatMessageRecord({
    required this.id,
    required this.role,
    required this.name,
    required this.hidden,
    required this.mes,
    required this.createdAt,
    List<String>? swipes,
    List<String>? candidateIds,
    this.swipeId = 0,
    List<Map<String, Object?>> variables = const [],
    List<Map<String, Object?>> swipeInfo = const [],
    Map<String, Object?> extra = const {},
  }) : swipes = List<String>.unmodifiable(swipes ?? [mes]),
       extra = ChatOpaqueData.freeze(extra) {
    if (_id.stringMatch(id) != id || id.length > 160 || name.length > maxNameLength) {
      if (id.length > 160 || name.length > maxNameLength) {
        _tooLarge();
      }
      _invalid();
    }
    if (this.swipes.length > maxSwipes || variables.length > maxSwipes ||
        swipeInfo.length > maxSwipes) {
      _tooLarge();
    }
    if (this.swipes.isEmpty || swipeId < 0 || swipeId >= this.swipes.length ||
        this.swipes[swipeId] != mes || variables.length > this.swipes.length ||
        swipeInfo.length > this.swipes.length) {
      _invalid();
    }
    for (final text in this.swipes) {
      final limit = role == ChatMessageRole.user
          ? ChatMessageLimits.user : ChatMessageLimits.assistant;
      if (text.length > limit) {
        _tooLarge();
      }
    }
    this.candidateIds = ChatCandidateIdentity.resolve(
      messageId: id, count: this.swipes.length, ids: candidateIds,
    );
    this.variables = _aligned(variables, this.swipes.length);
    this.swipeInfo = _aligned(swipeInfo, this.swipes.length);
  }

  static const maxSwipes = 16;
  static const maxNameLength = 160;
  static final _id = RegExp(r'^msg-[a-z0-9-]+$');

  final String id;
  final ChatMessageRole role;
  final String name;
  final bool hidden;
  final String mes;
  final List<String> swipes;
  /// 与正文、变量和候选信息一同移动，外部 swipe_id 仍是当前数组位置。
  late final List<String> candidateIds;
  final int swipeId;
  late final List<Map<String, Object?>> variables;
  late final List<Map<String, Object?>> swipeInfo;
  final Map<String, Object?> extra;
  final DateTime createdAt;

  String? candidateIdAt(int index) =>
      index < 0 || index >= candidateIds.length ? null : candidateIds[index];

  Map<String, Object?> get selectedVariables => variables[swipeId];
  Map<String, Object?> get selectedInfo => swipeInfo[swipeId];

  /// Invalid candidate indices are a no-op for callers using external indices.
  ChatMessageRecord? selectSwipe(int index) {
    if (index < 0 || index >= swipes.length) {
      return null;
    }
    return ChatMessageRecord(id: id, role: role, name: name, hidden: hidden,
      mes: swipes[index], createdAt: createdAt, swipes: swipes,
      candidateIds: candidateIds, swipeId: index,
      variables: variables, swipeInfo: swipeInfo, extra: extra);
  }

  /// Legacy edits replace only the selected candidate; deletion erases all.
  ChatMessageRecord withLegacyText(String text, {required bool hidden,
      bool deleted = false}) => ChatMessageRecord(
    id: id, role: role, name: name, hidden: hidden, mes: text,
    createdAt: createdAt, swipes: deleted ? [text] : [
      for (var i = 0; i < swipes.length; i++) i == swipeId ? text : swipes[i],
    ], candidateIds: deleted ? [candidateIds[swipeId]] : candidateIds,
    swipeId: deleted ? 0 : swipeId,
    variables: deleted ? const [] : variables,
    swipeInfo: deleted ? const [] : swipeInfo, extra: extra,
  );

  ChatMessageRecord withExtra(Map<String, Object?> value) => ChatMessageRecord(
    id: id, role: role, name: name, hidden: hidden, mes: mes, createdAt: createdAt,
    swipes: swipes, candidateIds: candidateIds, swipeId: swipeId,
    variables: variables, swipeInfo: swipeInfo, extra: value,
  );

  static List<Map<String, Object?>> _aligned(
      List<Map<String, Object?>> values, int count) =>
      List<Map<String, Object?>>.unmodifiable([
        for (var i = 0; i < count; i++)
          ChatOpaqueData.freeze(i < values.length ? values[i] : const {}),
      ]);

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
  static Never _tooLarge() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);

  @override
  String toString() => 'ChatMessageRecord(${role.name}, <redacted>)';
}
