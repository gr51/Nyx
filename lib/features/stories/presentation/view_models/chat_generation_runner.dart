// 消费单次流式生成并转换回合状态，所有事件先检查当前会话身份以屏蔽迟到结果；回复结束时交给规则改写。
import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_event.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_route_executor.dart';
import 'chat_generation_attempt.dart';

final class ChatGenerationRunner {
  const ChatGenerationRunner(this.repository);
  final ChatGenerationRepository repository;

  Future<void> run({
    required ChatGenerationAttempt attempt,
    required bool Function() isCurrent,
    required void Function() onDelta,
    required void Function() onComplete,
    required void Function(ChatFailureKind, ChatTurnStatus) onFailure,

    /// What a finished reply is kept as; null keeps it as it arrived.
    Future<String> Function(String text)? rewriteReply,
  }) async {
    try {
      final operation = ChatRouteExecutor(repository).generate(
        plan: attempt.plan!,
        messages: attempt.messages,
        sampling: attempt.sampling,
        isCurrent: isCurrent,
        onAttempts: (attempts) {
          attempt.replace(
            (turn) => turn.withRouting(turn.routing!.withAttempts(attempts)),
          );
          onDelta();
        },
      );
      attempt.operation = operation;
      await for (final event in operation.events) {
        if (!isCurrent()) return;
        switch (event) {
          case ChatTextDelta(:final text):
            attempt.replace(
              (turn) => turn.withReply(
                text: turn.assistantText + text,
                status: ChatTurnStatus.generating,
              ),
            );
            onDelta();
          case ChatCompleted(:final reason):
            if (attempt.turn!.assistantText.trim().isEmpty) {
              onFailure(ChatFailureKind.emptyResponse, ChatTurnStatus.failed);
              return;
            }
            if (rewriteReply != null) {
              final kept = await rewriteReply(attempt.turn!.assistantText);
              if (!isCurrent()) return;
              attempt.replace(
                (turn) => turn.withReply(
                  text: kept,
                  status: ChatTurnStatus.generating,
                ),
              );
            }
            if (reason == ChatFinishReason.stop) {
              attempt.replace(
                (turn) => turn.withReply(
                  text: turn.assistantText,
                  status: ChatTurnStatus.complete,
                ),
              );
              onComplete();
            } else {
              onFailure(
                reason == ChatFinishReason.length
                    ? ChatFailureKind.length
                    : ChatFailureKind.contentFilter,
                ChatTurnStatus.truncated,
              );
            }
            return;
        }
      }
      if (isCurrent()) {
        onFailure(ChatFailureKind.interrupted, ChatTurnStatus.failed);
      }
    } on ChatFailure catch (failure) {
      if (isCurrent()) onFailure(failure.kind, ChatTurnStatus.failed);
    } catch (_) {
      if (isCurrent()) {
        onFailure(ChatFailureKind.request, ChatTurnStatus.failed);
      }
    } finally {
      attempt.operation?.cancel();
    }
  }
}
