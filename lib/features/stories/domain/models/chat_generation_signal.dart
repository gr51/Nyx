// 定义带生成身份的流生命周期及不携带底层异常的最终结果。
import 'chat_failure.dart';
import 'chat_generation_event.dart';

enum ChatGenerationSignalKind { started, delta, completed, failed, stopped, ended }

final class ChatGenerationSignal {
  const ChatGenerationSignal({
    required this.generationId,
    required this.kind,
    this.event,
    this.failure,
  });

  final String generationId;
  final ChatGenerationSignalKind kind;
  final ChatGenerationEvent? event;
  final ChatFailureKind? failure;

  @override
  String toString() => 'ChatGenerationSignal(${kind.name}, <redacted>)';
}

enum ChatGenerationResultKind { completed, failed, stopped }

final class ChatGenerationResult {
  const ChatGenerationResult({
    required this.kind,
    this.text,
    this.reason,
    this.failure,
  });

  final ChatGenerationResultKind kind;

  /// Real transport text on completion, including length/filter completions.
  /// Null on failure or cancellation; reasoning is never returned here.
  final String? text;
  final ChatFinishReason? reason;
  final ChatFailureKind? failure;

  @override
  String toString() => 'ChatGenerationResult(${kind.name}, <redacted>)';
}
