// 抽象独立且可取消的生成操作，隔离请求实现与界面状态。
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';

import '../models/chat_generation_event.dart';
import '../models/chat_message.dart';

abstract interface class ChatGenerationRepository {
  /// Each call owns its transport and has no automatic retries or persistence.
  ChatGeneration generate({
    required ModelConnection connection,
    required List<ChatMessage> messages,
  });
}

abstract interface class ChatGeneration {
  /// Single-subscription stream; subscribing starts the request.
  Stream<ChatGenerationEvent> get events;

  /// Synchronously requests cancellation. Safe before listening and idempotent.
  /// No content or failure events may be emitted after this call.
  void cancel();
}
