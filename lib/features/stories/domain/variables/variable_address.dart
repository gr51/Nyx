// 定义持久变量的作用域与稳定地址，将消息变量精确隔离到聊天、消息和 swipe。
import '../models/chat_session_failure.dart';

enum VariableScope { global, character, chat, message }

final class VariableAddress {
  VariableAddress.global()
    : scope = VariableScope.global,
      ownerId = null,
      messageId = null,
      swipeId = null;

  VariableAddress.character(String characterId)
    : scope = VariableScope.character,
      ownerId = validateId(characterId),
      messageId = null,
      swipeId = null;

  VariableAddress.chat(String chatId)
    : scope = VariableScope.chat,
      ownerId = validateId(chatId),
      messageId = null,
      swipeId = null;

  VariableAddress.message({
    required String chatId,
    required String messageId,
    required int swipeId,
  }) : scope = VariableScope.message,
       ownerId = validateId(chatId),
       messageId = validateId(messageId),
       swipeId = _swipe(swipeId);

  static const maxIdLength = 256;
  static const maxSwipeId = 1023;

  final VariableScope scope;
  final String? ownerId;
  final String? messageId;
  final int? swipeId;

  static String validateId(String value) {
    if (value.length > maxIdLength) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    if (value.isEmpty ||
        value.trim() != value ||
        value.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
    return value;
  }

  static int _swipe(int value) {
    if (value < 0) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
    if (value > maxSwipeId) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    return value;
  }

  @override
  bool operator ==(Object other) => other is VariableAddress &&
      scope == other.scope && ownerId == other.ownerId &&
      messageId == other.messageId && swipeId == other.swipeId;

  @override
  int get hashCode => Object.hash(scope, ownerId, messageId, swipeId);

  @override
  String toString() => 'VariableAddress(${scope.name}, <redacted>)';
}
