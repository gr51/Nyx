// 通过带安全身份的生成服务消费流式正文与临时推理，隔离迟到结果并更新当前轮。
import 'dart:async';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_event.dart';
import '../../domain/models/chat_generation_signal.dart';
import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_generation_service.dart';
import 'chat_generation_adapter.dart';
import 'chat_generation_attempt.dart';
import 'chat_generation_controller.dart';

final class ChatGenerationRunner {
  const ChatGenerationRunner(this.repository, {this.generations});
  final ChatGenerationRepository repository;

  /// Share a session-owned service for cancellation by id and injections.
  final ChatGenerationService? generations;

  Future<void> run({
    required ChatGenerationAttempt attempt,
    required bool Function() isCurrent,
    required void Function() onDelta,
    required void Function() onReasoningDelta,
    required FutureOr<void> Function() onComplete,
    required void Function(ChatFailureKind, ChatTurnStatus) onFailure,
    void Function(int? reportedContextLimit)? onContextOverflow,
    void Function()? onCandidateProgress,

    /// What a finished reply is kept as; null keeps it as it arrived.
    Future<String> Function(String text)? rewriteReply,
  }) async {
    ChatGenerationController? activeOperation;

    try {
      if (!isCurrent()) return;
      final generation = (generations ?? ChatGenerationService(repository))
          .start(
            targetTurnId: attempt.turnId!,
            plan: attempt.plan!,
            messages: attempt.messages,
            prepareMessages: attempt.prepareMessages,
            request: attempt.generationRequest,
            sampling: attempt.sampling,
            isCurrent: isCurrent,
            onAttempts: (attempts) {
              if (attempt.isImpersonation) return;
              attempt.updateReply(
                (reply) =>
                    reply.withRouting(reply.routing!.withAttempts(attempts)),
              );
              onDelta();
            },
          );
      attempt.generationId = generation.id;
      final operation = ChatGenerationController(
        ChatGenerationAdapter(generation),
      );
      activeOperation = operation;
      attempt.operation = operation;
      events:
      await for (final event in operation.events) {
        if (!isCurrent()) return;
        if (operation.isCancelled) break;
        switch (event) {
          case ChatReasoningDelta(:final text):
            if (attempt.appendReasoning(text)) {
              onReasoningDelta();
            }
          case ChatTextDelta(:final text):
            if (attempt.isImpersonation) {
              if (text.length >
                  ChatMessageLimits.user - attempt.candidateLength) {
                onFailure(
                  ChatFailureKind.responseTooLarge,
                  ChatTurnStatus.truncated,
                );
                return;
              }
              if (text.isNotEmpty) {
                attempt.appendCandidate(text);
                onCandidateProgress?.call();
              }
              continue;
            }
            final currentText = attempt.turn!.assistantText;
            if (text.length >
                ChatMessageLimits.assistant - currentText.length) {
              // 单次输出的限制不含续写前缀；不可让整条候选变得无法落盘。
              onFailure(
                ChatFailureKind.responseTooLarge,
                ChatTurnStatus.truncated,
              );
              return;
            }
            attempt.updateReply(
              (reply) => reply.withReply(
                text: currentText + text,
                status: ChatTurnStatus.generating,
              ),
            );
            onDelta();
          case ChatCompleted(:final reason):
            final generated = attempt.isImpersonation
                ? attempt.candidate
                : attempt.turn!.assistantText;
            if (generated.trim().isEmpty) {
              onFailure(ChatFailureKind.emptyResponse, ChatTurnStatus.failed);
              return;
            }
            if (rewriteReply != null) {
              final prefix = attempt.continuationPrefix;
              final source = attempt.isContinuation
                  ? generated.substring(prefix.length)
                  : generated;
              final kept = await operation.untilCancelled(
                () => rewriteReply(source),
              );
              if (!isCurrent()) return;
              if (kept == null || operation.isCancelled) break events;
              if (attempt.isImpersonation) {
                // 改写后重新检查整份草稿；超限时保留已接收的原文。
                if (kept.length > ChatMessageLimits.user) {
                  onFailure(
                    ChatFailureKind.responseTooLarge,
                    ChatTurnStatus.truncated,
                  );
                  return;
                }
                attempt.replaceCandidate(kept);
                onCandidateProgress?.call();
              } else {
                if (kept.length >
                    ChatMessageLimits.assistant - prefix.length) {
                  // 改写失败保留已接收正文，并明确结束为超限，避免显示为成功。
                  onFailure(
                    ChatFailureKind.responseTooLarge,
                    ChatTurnStatus.truncated,
                  );
                  return;
                }
                attempt.updateReply(
                  (reply) => reply.withReply(
                    text: prefix + kept,
                    status: ChatTurnStatus.generating,
                  ),
                );
              }
            }
            if (!isCurrent()) return;
            if (operation.isCancelled) break events;
            if (reason == ChatFinishReason.stop) {
              if (!attempt.isImpersonation) {
                attempt.updateReply(
                  (reply) => reply.withReply(
                    text: reply.text,
                    status: ChatTurnStatus.complete,
                  ),
                );
              }
              await onComplete();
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
        final result = await generation.result;
        if (isCurrent()) {
          onFailure(
            ChatFailureKind.interrupted,
            operation.isCancelled ||
                    result.kind == ChatGenerationResultKind.stopped
                ? ChatTurnStatus.stopped
                : ChatTurnStatus.failed,
          );
        }
      }
    } catch (error) {
      if (!isCurrent()) return;
      if (activeOperation?.isCancelled ?? false) {
        onFailure(ChatFailureKind.interrupted, ChatTurnStatus.stopped);
      } else {
        if (error is ChatFailure &&
            error.kind == ChatFailureKind.requestTooLarge) {
          onContextOverflow?.call(error.reportedContextLimit);
        }
        onFailure(
          error is ChatFailure ? error.kind : ChatFailureKind.request,
          ChatTurnStatus.failed,
        );
      }
    } finally {
      activeOperation?.cancel();
    }
  }
}
