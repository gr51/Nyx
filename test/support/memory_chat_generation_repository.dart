// 提供可控聊天生成测试替身，记录请求并模拟增量事件、完成与取消。
import 'dart:async';

import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';

final class MemoryChatGenerationRepository implements ChatGenerationRepository {
  final List<MemoryChatGeneration> calls = [];

  @override
  ChatGeneration generate({
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  }) {
    final call = MemoryChatGeneration(
      connection,
      List.unmodifiable(messages),
      sampling,
    );
    calls.add(call);
    return call;
  }

  Future<void> dispose() async {
    for (final call in calls) {
      if (call.controller.isClosed) continue;
      unawaited(call.controller.close());
    }
  }
}

final class MemoryChatGeneration implements ChatGeneration {
  MemoryChatGeneration(
    this.connection,
    this.messages, [
    this.sampling = const SamplingParameters(),
  ]);
  final ModelConnection connection;
  final List<ChatMessage> messages;
  final SamplingParameters sampling;
  // Intentionally permits late events after cancellation to exercise VM guards.
  final controller = StreamController<ChatGenerationEvent>();
  int cancellations = 0;

  @override
  Stream<ChatGenerationEvent> get events => controller.stream;

  @override
  void cancel() {
    cancellations++;
  }

  void text(String text) => controller.add(ChatTextDelta(text));
  void reasoning(String text) => controller.add(ChatReasoningDelta(text));
  void finish([ChatFinishReason reason = ChatFinishReason.stop]) =>
      controller.add(ChatCompleted(reason));
  void fail(Object error) => controller.addError(error);
}
