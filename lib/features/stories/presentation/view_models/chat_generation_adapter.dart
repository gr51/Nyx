// 将带身份的生成生命周期机械投影为既有 runner 消费的正文与推理事件。
import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_event.dart';
import '../../domain/models/chat_generation_signal.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_generation_service.dart';

final class ChatGenerationAdapter implements ChatGeneration {
  const ChatGenerationAdapter(this.generation);

  final ChatManagedGeneration generation;

  @override
  Stream<ChatGenerationEvent> get events => generation.signals
      .where((signal) => signal.kind == ChatGenerationSignalKind.delta ||
          signal.kind == ChatGenerationSignalKind.completed ||
          signal.kind == ChatGenerationSignalKind.failed)
      .map((signal) {
        if (signal.kind == ChatGenerationSignalKind.failed) {
          throw ChatFailure(signal.failure!);
        }
        return signal.event!;
      });

  @override
  void cancel() => generation.cancel();
}
