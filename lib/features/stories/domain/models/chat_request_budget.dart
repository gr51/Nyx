// 描述一次聊天请求的词元与字节预算，并保存组装后的裁剪统计。
import 'chat_message.dart';

final class ChatRequestBudget {
  const ChatRequestBudget({
    required this.contextTokens,
    required this.replyTokens,
    required this.maxRequestBytes,
  });

  /// The preset's total context window; null leaves token pruning disabled.
  final int? contextTokens;

  /// Tokens reserved for the reply, including the transport default.
  final int replyTokens;

  /// The transport's encoded request ceiling; null disables byte pruning.
  final int? maxRequestBytes;

  /// Tokens available for the prompt after reserving the reply.
  int? get promptTokens {
    final context = contextTokens;
    return context == null ? null : context - replyTokens;
  }
}

final class ChatAssembledRequest {
  ChatAssembledRequest({
    required List<ChatMessage> messages,
    required this.estimatedTokens,
    required this.keptHistoryMessages,
    required this.droppedHistoryMessages,
    required this.droppedExampleBlocks,
    required this.contextTokens,
    this.budgetExceeded = false,
  }) : messages = List.unmodifiable(messages);

  final List<ChatMessage> messages;
  final int estimatedTokens;
  final int keptHistoryMessages;
  final int droppedHistoryMessages;
  final int droppedExampleBlocks;
  final int? contextTokens;
  final bool budgetExceeded;
}

/// The mandatory request alone cannot fit the configured budget.
final class ChatRequestBudgetExceeded implements Exception {
  const ChatRequestBudgetExceeded(this.request);

  final ChatAssembledRequest request;

  @override
  String toString() => 'ChatRequestBudgetExceeded(<redacted>)';
}
