// 只保留有界角色标记请求文本与预算估算统计，展示截断不参与真实请求裁剪。
import 'chat_message.dart';
import 'chat_request_budget.dart';

final class ChatPromptPreview {
  ChatPromptPreview._(
    this.messages,
    this.omitted,
    this.isRetry, {
    this.estimatedTokens,
    this.contextTokens,
    this.keptHistoryMessages,
    this.droppedHistoryMessages = 0,
    this.droppedExampleBlocks = 0,
    this.budgetExceeded = false,
    this.contentTokens,
    this.contentTokensExact = false,
  });
  static const maxMessages = 200;
  static const maxTextCodeUnits = 65536;
  factory ChatPromptPreview.fromMessages(
    List<ChatMessage> request, {
    required bool isRetry,
    ChatAssembledRequest? assembled,
  }) {
    final shown = <ChatMessage>[];
    var remaining = maxTextCodeUnits;
    var omitted = false;
    for (final message in request) {
      remaining -= message.role.value.length + 3 + (shown.isEmpty ? 0 : 2);
      if (shown.length == maxMessages || remaining <= 0) {
        omitted = true;
        break;
      }
      var end = message.content.length;
      if (end > remaining) {
        end = remaining;
        if (end > 0 &&
            message.content.codeUnitAt(end - 1) >= 0xd800 &&
            message.content.codeUnitAt(end - 1) <= 0xdbff) {
          end--;
        }
        omitted = true;
      }
      shown.add(
        ChatMessage(
          role: message.role,
          content: message.content.substring(0, end),
          images: message.images,
        ),
      );
      remaining -= end;
      if (omitted) break;
    }
    return ChatPromptPreview._(
      List.unmodifiable(shown),
      omitted,
      isRetry,
      estimatedTokens: assembled?.estimatedTokens,
      contextTokens: assembled?.contextTokens,
      keptHistoryMessages: assembled?.keptHistoryMessages,
      droppedHistoryMessages: assembled?.droppedHistoryMessages ?? 0,
      droppedExampleBlocks: assembled?.droppedExampleBlocks ?? 0,
      budgetExceeded: assembled?.budgetExceeded ?? false,
      contentTokens: assembled?.contentTokens,
      contentTokensExact: assembled?.contentTokensExact ?? false,
    );
  }
  final List<ChatMessage> messages;
  final bool omitted;
  final bool isRetry;
  final int? estimatedTokens;
  final int? contextTokens;
  final int? keptHistoryMessages;
  final int droppedHistoryMessages;
  final int droppedExampleBlocks;
  final bool budgetExceeded;

  /// 仅正文的词元数，与含包装预留的估算总量区分展示。
  final int? contentTokens;
  final bool contentTokensExact;
  String get requestText => [
    for (final message in messages)
      '[${message.role.value}]\n${message.content}'
      '${[for (final image in message.images) '\n[图片 ${image.width}×${image.height}，image/jpeg]'].join()}',
  ].join('\n\n');
}
