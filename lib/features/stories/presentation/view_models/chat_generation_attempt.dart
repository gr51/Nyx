// 区分发送、重试和重新生成，隔离临时推理、草稿和迟到结果。
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/domain/models/prompt_generation_mode.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';

import '../../domain/models/chat_generation_request.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_routing.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/services/chat_rule_evaluation.dart';
import '../../domain/repositories/chat_generation_repository.dart';

enum ChatGenerationMode { send, retry, regenerate, continueReply, impersonate }

final class ChatGenerationAttempt {
  ChatGenerationAttempt({
    required this.session,
    required this.text,
    required this.retryId,
    this.mode = ChatGenerationMode.send,
    this.continuationPrefix = '',
    this.existingUser,
    this.assistantOnly = false,
  }) : draftRevision = session.draftRevision,
       mayClearDraft =
           !assistantOnly &&
           existingUser == null &&
           mode != ChatGenerationMode.regenerate &&
           mode != ChatGenerationMode.continueReply &&
           mode != ChatGenerationMode.impersonate &&
           (retryId == null
               ? session.draft.trim() == text
               : session.restoredTurnId == retryId &&
                     session.draft.trim() == text);

  final ChatSession session;

  /// What was typed. The turn keeps what the rules of the session made of it.
  final String text;
  final ChatMessageRecord? existingUser;
  final bool assistantOnly;
  final String? retryId;
  final ChatGenerationMode mode;
  PromptGenerationMode get promptMode => switch (mode) {
    ChatGenerationMode.send || ChatGenerationMode.retry =>
      PromptGenerationMode.normal,
    ChatGenerationMode.regenerate => PromptGenerationMode.regenerate,
    ChatGenerationMode.continueReply => PromptGenerationMode.continueReply,
    ChatGenerationMode.impersonate => PromptGenerationMode.impersonate,
  };

  bool get isRegeneration => mode == ChatGenerationMode.regenerate;
  bool get isRetry => mode == ChatGenerationMode.retry;
  bool get isContinuation => mode == ChatGenerationMode.continueReply;
  bool get isImpersonation => mode == ChatGenerationMode.impersonate;
  final String continuationPrefix;
  String candidate = '';
  int draftRevision;
  final bool mayClearDraft;
  String? turnId;
  int? restoreRevision;
  ChatTurn? previousTurn;
  String? previousRestoredTurnId;
  ChatGeneration? operation;

  /// Transient capability identity; never persisted in the session document.
  String? generationId;
  ChatGenerationRequest? generationRequest;
  ModelExecutionPlan? plan;
  List<ChatMessage> messages = const [];
  SamplingParameters sampling = const SamplingParameters();
  static const maxReasoningCodeUnits = 256 * 1024;
  final _reasoning = StringBuffer();
  bool _reasoningFull = false;

  /// Transient only: never copied into the turn or a session snapshot.
  String get reasoning => _reasoning.toString();

  /// Returns whether visible reasoning changed. Once capped, later deltas are
  /// ignored without affecting the reply or splitting a UTF-16 surrogate pair.
  bool appendReasoning(String text) {
    if (_reasoningFull || text.isEmpty) {
      return false;
    }
    final available = maxReasoningCodeUnits - _reasoning.length;
    var kept = text.length;
    if (kept >= available) {
      kept = available;
      _reasoningFull = true;
      if (kept > 0) {
        final last = text.codeUnitAt(kept - 1);
        // Its low surrogate may arrive in a later delta that the cap drops.
        if (last >= 0xd800 && last <= 0xdbff) {
          kept--;
        }
      }
    }
    if (kept == 0) {
      return false;
    }
    _reasoning.write(kept == text.length ? text : text.substring(0, kept));
    return true;
  }

  /// The rules this turn runs under, for its reply.
  List<RegexRule> rules = const [];
  ChatRuleEvaluation? nativeRules;
  List<ChatRoutingCursor>? previousCursors;
  List<ChatRoutingCursor>? allocatedCursors;
  WorldbookTimingCheckpoint? previousWorldbookTiming;
  WorldbookTimingCheckpoint? allocatedWorldbookTiming;

  void rollbackAllocation() {
    if (identical(session.worldbookTiming, allocatedWorldbookTiming)) {
      session.worldbookTiming = previousWorldbookTiming;
    }
    if (identical(session.routingCursors, allocatedCursors)) {
      session.routingCursors = previousCursors ?? const [];
    }
  }

  ChatTurn? get turn {
    for (final turn in session.turns) {
      if (turn.id == turnId) {
        return turn;
      }
    }
    return null;
  }

  void replace(ChatTurn Function(ChatTurn) update) {
    final id = turnId;
    if (id != null) session.updateTurn(id, update);
  }
  void restoreDraft() {
    if (isRegeneration || isContinuation || isImpersonation) {
      return;
    }
    if (restoreRevision == session.draftRevision) {
      // A turn that stays is retried as it was kept, not rewritten again.
      final kept = turn;
      session.draft = kept?.userText ?? text;
      session.draftRevision++;
      session.restoredTurnId = kept?.id;
    }
  }

  /// Empty appended alternatives are transient; retain an in-place retry slot.
  void discardEmptyRegeneration() {
    final previous = previousTurn;
    final current = turn;
    if (!isRegeneration ||
        previous == null ||
        current == null ||
        current.assistantText.isNotEmpty ||
        current.replies.length <= previous.replies.length) {
      return;
    }
    replace((_) => previous);
  }
}
