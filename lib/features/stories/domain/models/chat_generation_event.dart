// 定义独立的流式正文、推理增量与完成原因，供生成状态机按类型消费。
sealed class ChatGenerationEvent {
  const ChatGenerationEvent();
}

final class ChatTextDelta extends ChatGenerationEvent {
  const ChatTextDelta(this.text);

  final String text;

  @override
  String toString() => 'ChatTextDelta(<redacted>)';
}

final class ChatReasoningDelta extends ChatGenerationEvent {
  const ChatReasoningDelta(this.text);

  final String text;

  @override
  String toString() => 'ChatReasoningDelta(<redacted>)';
}

enum ChatFinishReason { stop, length, contentFilter }

final class ChatCompleted extends ChatGenerationEvent {
  const ChatCompleted(
    this.reason, {
    this.toolCalls = const [],
    this.providerFinishReason,
    this.providerParts = const [],
  });

  final ChatFinishReason reason;
  final List<Map<String, Object?>> toolCalls;
  final String? providerFinishReason;
  final List<Map<String, Object?>> providerParts;
}
