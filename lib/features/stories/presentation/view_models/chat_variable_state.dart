// 定义按表值比较的会话变量切片，避免无关的会话修订触发订阅更新。
import '../../domain/variables/variable_address.dart';
import '../../domain/variables/variable_snapshot.dart';
import '../../domain/variables/variable_values.dart';

final class ChatVariableState {
  ChatVariableState({required this.sessionId, required VariableSnapshot? snapshot})
    : values = snapshot?.values ?? const {};

  final String? sessionId;
  final Map<VariableAddress, VariableValues> values;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatVariableState &&
          sessionId == other.sessionId &&
          values.length == other.values.length &&
          values.entries.every((entry) => sameChatSnapshotValue(
            entry.value.entries,
            other.values[entry.key]?.entries,
          ));

  @override
  int get hashCode => Object.hash(
    sessionId,
    Object.hashAllUnordered(values.entries.map(
      (entry) => Object.hash(entry.key, hashChatSnapshotValue(entry.value.entries)),
    )),
  );
}

// 变量表和消息元数据均为有界且已冻结的 JSON 值树。
bool sameChatSnapshotValue(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map<String, Object?> || b is Map<String, Object?>) {
    if (a is! Map<String, Object?> || b is! Map<String, Object?>) return false;
    return a.length == b.length &&
        a.entries.every((entry) =>
          b.containsKey(entry.key) && sameChatSnapshotValue(entry.value, b[entry.key]));
  }
  if (a is List<Object?> || b is List<Object?>) {
    if (a is! List<Object?> || b is! List<Object?> || a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (!sameChatSnapshotValue(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is int || b is int) return a is int && b is int && a == b;
  if (a is double || b is double) {
    return a is double && b is double &&
        a == b && a.isNegative == b.isNegative;
  }
  return a == b;
}

int hashChatSnapshotValue(Object? value) {
  if (value is Map<String, Object?>) {
    return Object.hash(
      _chatMapTag,
      Object.hashAllUnordered(value.entries.map(
        (entry) => Object.hash(entry.key, hashChatSnapshotValue(entry.value)),
      )),
    );
  }
  if (value is List<Object?>) {
    return Object.hash(_chatListTag, Object.hashAll(value.map(hashChatSnapshotValue)));
  }
  if (value is int) return Object.hash(_chatIntTag, value);
  if (value is double) {
    return Object.hash(_chatDoubleTag, value, value.isNegative);
  }
  return Object.hash(_chatScalarTag, value);
}

const _chatMapTag = 1;
const _chatListTag = 2;
const _chatIntTag = 3;
const _chatDoubleTag = 4;
const _chatScalarTag = 5;
