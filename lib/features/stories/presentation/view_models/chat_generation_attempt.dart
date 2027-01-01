// 区分发送、重试和重新生成，隔离临时推理、草稿和迟到结果。
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/domain/models/prompt_generation_mode.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/rules/domain/services/rule_engine.dart';

import '../../domain/models/chat_generation_request.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_image_attachment.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_stream_writes.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_reply.dart';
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
    this.requiresReplyProjection = false,
    this.mode = ChatGenerationMode.send,
    this.continuationPrefix = '',
    this.existingUser,
    this.assistantOnly = false,
    this.images = const [],
    bool preserveDraft = false,
    String? guidance,
    String? guidanceSourceReply,
  }) : guidance = _normalizeGuidance(guidance),
       guidanceSourceReply = _normalizeGuidance(guidance) == null
           ? null
           : _normalizeGuidanceSource(guidanceSourceReply),
       draftRevision = session.draftRevision,
       mayClearDraft =
           !preserveDraft &&
           !assistantOnly &&
           existingUser == null &&
           mode != ChatGenerationMode.regenerate &&
           mode != ChatGenerationMode.continueReply &&
           mode != ChatGenerationMode.impersonate &&
           (retryId == null
               ? session.draft.trim() == text
               : session.restoredTurnId == retryId &&
                     session.draft.trim() == text);

  static const maxGuidanceLength = 2000;
  static const maxGuidanceSourceLength = 6000;

  static String? _normalizeGuidance(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    return trimmed.length > maxGuidanceLength
        ? trimmed.substring(0, maxGuidanceLength)
        : trimmed;
  }

  static String? _normalizeGuidanceSource(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    return trimmed.length > maxGuidanceSourceLength
        ? '${trimmed.substring(0, maxGuidanceSourceLength)}…'
        : trimmed;
  }

  final ChatSession session;
  final bool requiresReplyProjection;

  /// What was typed. The turn keeps what the rules of the session made of it.
  final String text;

  /// 仅限本轮重写的临时修改意见，不写入历史也不延续到下一轮。
  final String? guidance;

  /// 待改写的原回复截断参考，仅在带意见重写时提供给模型。
  final String? guidanceSourceReply;
  final ChatMessageRecord? existingUser;
  final List<ChatImageAttachment> images;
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
  Future<List<ChatMessage>> Function(ModelExecutionCandidate candidate)?
      prepareMessages;
  SamplingParameters sampling = const SamplingParameters();

  // 仅在草稿发布或生成收尾时展开字符串，长度检查直接读取缓冲区。
  final _candidateBuffer = StringBuffer();
  String? _candidateSnapshot;
  bool _candidatePending = false;
  int get candidateLength => _candidateBuffer.length;
  String get candidate => _candidateSnapshot ??= _candidateBuffer.toString();
  void appendCandidate(String text) {
    _candidateBuffer.write(text);
    _candidateSnapshot = null;
    _candidatePending = true;
  }

  void replaceCandidate(String text) {
    _candidateBuffer
      ..clear()
      ..write(text);
    _candidateSnapshot = text;
    _candidatePending = true;
  }

  String? takePendingCandidate() {
    if (!_candidatePending) return null;
    _candidatePending = false;
    return candidate;
  }

  static const maxReasoningCodeUnits = 256 * 1024;
  final _reasoning = StringBuffer();
  String? _reasoningSnapshot;
  bool _reasoningFull = false;

  /// Transient only: never copied into the turn or a session snapshot.
  String get reasoning => _reasoningSnapshot ??= _reasoning.toString();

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
    _reasoningSnapshot = null;
    return true;
  }

  /// The rules this turn runs under, for its reply.
  List<RegexRule> rules = const [];
  ChatRuleEvaluation? nativeRules;
  List<RuleGenerationRequest> completionRuleRequests = const [];
  List<String> completionRuleNotices = const [];
  NyxCardPreferences? cardPreferences;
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

  /// 本次生成写入的候选身份；未设置时指向回合当前选中的候选。
  String? candidateId;

  String? get _targetCandidateId {
    final current = turn;
    return candidateId ??
        current?.assistantCandidateIds[current.selectedReply];
  }

  /// 只改写本次生成的候选，不回写整个回合。
  void updateReply(ChatReply Function(ChatReply reply) update) {
    final id = turnId;
    final candidate = _targetCandidateId;
    if (id == null || candidate == null) return;
    session.replaceMessageStream(
      session.messageStream.withCandidate(id, candidate, update),
    );
  }

  /// 撤销本次生成对既有回合的改写：移除新增候选，或还原被覆盖候选的原状态。
  void restorePrevious() {
    final previous = previousTurn;
    final id = turnId;
    final candidate = candidateId;
    if (previous == null || id == null) return;
    final previousId = previous.assistantCandidateIds[previous.selectedReply];
    final stream = session.messageStream;
    session.replaceMessageStream(
      candidate != null && !previous.assistantCandidateIds.contains(candidate)
          ? stream.withoutCandidate(id, candidate, select: previousId)
          : stream.withCandidate(
              id,
              previousId,
              (_) => previous.replies[previous.selectedReply],
            ),
    );
  }

  /// 写入本次生成的待定候选：新回合追加，非空重新生成追加新身份候选，其余覆盖选中候选。
  void installPending(ChatReply reply, {required String userText}) {
    final previous = previousTurn;
    final id = turnId!;
    if (previous == null) {
      session.appendTurn(
        ChatTurn.withReplies(
          id: id,
          userText: assistantOnly ? '' : (existingUser?.mes ?? userText),
          userVisibility: assistantOnly
              ? ChatMessageVisibility.deleted
              : ChatMessageVisibility.visible,
          replies: [reply],
        ),
        existingUser: existingUser,
        assistantOnly: assistantOnly,
      );
      if (images.isNotEmpty) {
        final stream = session.messageStream;
        final userId = stream.turnLinks.where((link) => link.state.id == id).single.userMessageId;
        session.replaceMessageStream(stream.copyWith(messages: [
          for (final record in stream.messages)
            if (record.id == userId)
              record.withExtra({...record.extra, 'media': [for (final image in images) image.metadata]})
            else record,
        ]));
      }
      candidateId = turn!.assistantCandidateIds.single;
    } else if (isRegeneration && previous.assistantText.isNotEmpty) {
      // 重新生成追加新身份候选，旧候选及其变量不被改写。
      session.replaceMessageStream(
        session.messageStream.withAppendedCandidate(id, reply),
      );
      final appended = turn!;
      candidateId = appended.assistantCandidateIds[appended.selectedReply];
    } else {
      candidateId = previous.assistantCandidateIds[previous.selectedReply];
      updateReply((_) => reply);
    }
  }

  /// 撤销 [installPending]：移除新回合，或还原既有回合。
  void rollbackPending() {
    final id = turnId;
    if (previousTurn != null) {
      restorePrevious();
    } else if (id != null && session.turns.any((t) => t.id == id)) {
      session.removeTurn(id, keepUserMessage: existingUser != null);
    }
  }

  /// 保存被阻止后恢复草稿与 restoredTurnId 标记。
  void restoreAfterBlockedSave() {
    final previousId = previousRestoredTurnId;
    if (assistantOnly &&
        previousTurn == null &&
        previousId != null &&
        session.draftRevision == draftRevision &&
        session.restoredTurnId == null &&
        session.turns.lastOrNull?.id == previousId) {
      session.restoredTurnId = previousId;
    }
    if (!isRegeneration &&
        turnId != null &&
        session.restoredTurnId == turnId) {
      session.restoredTurnId =
          previousId != null && session.turns.any((t) => t.id == previousId)
          ? previousId
          : null;
    }
    restoreDraft();
    if (!isRegeneration &&
        session.restoredTurnId != null &&
        !session.turns.any((t) => t.id == session.restoredTurnId)) {
      session.restoredTurnId = null;
    }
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
    restorePrevious();
  }
}
