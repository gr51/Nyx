// 定义流式文本增量与完成原因，供生成状态机按类型消费。
sealed class ChatGenerationEvent {
  const ChatGenerationEvent();
}

final class ChatTextDelta extends ChatGenerationEvent {
  const ChatTextDelta(this.text);

  final String text;

  @override
  String toString() => 'ChatTextDelta(<redacted>)';
}

enum ChatFinishReason { stop, length, contentFilter }

final class ChatCompleted extends ChatGenerationEvent {
  const ChatCompleted(this.reason);

  final ChatFinishReason reason;
}
