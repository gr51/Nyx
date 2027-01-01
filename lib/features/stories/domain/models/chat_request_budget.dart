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
    if (context == null) return null;
    final remaining = context - replyTokens;
    return remaining < 0 ? 0 : remaining;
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
    this.contentTokens,
    this.contentTokensExact = false,
  }) : messages = List.unmodifiable(messages);

  final List<ChatMessage> messages;

  /// 含消息包装与请求收尾的保守总量，不能当作服务端用量精确值。
  final int estimatedTokens;

  /// 仅正文的词元数；真实分词器计量过时为精确值。
  final int? contentTokens;
  final bool contentTokensExact;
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
