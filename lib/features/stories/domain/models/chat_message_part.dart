// 定义可编辑的消息位置与正文限制，供编辑校验和持久化共用。
enum ChatMessagePart { opening, user, assistant }

abstract final class ChatMessageLimits {
  static const opening = 64 * 1024;
  static const user = 256 * 1024;
  static const assistant = 512 * 1024;

  static int forPart(ChatMessagePart part) => switch (part) {
    ChatMessagePart.opening => opening,
    ChatMessagePart.user => user,
    ChatMessagePart.assistant => assistant,
  };

  static bool accepts(ChatMessagePart part, String text) =>
      text.trim().isNotEmpty &&
      !text.contains('\u0000') &&
      text.length <= forPart(part);
}
