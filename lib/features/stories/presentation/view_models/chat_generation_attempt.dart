// 保存单次生成的身份、草稿版本和取消句柄，隔离迟到结果与后续用户输入。
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';

import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_routing.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/repositories/chat_generation_repository.dart';

final class ChatGenerationAttempt {
  ChatGenerationAttempt({
    required this.session,
    required this.text,
    required this.retryId,
  }) : draftRevision = session.draftRevision,
       mayClearDraft = retryId == null
           ? session.draft.trim() == text
           : session.restoredTurnId == retryId && session.draft.trim() == text;

  final ChatSession session;

  /// What was typed. The turn keeps what the rules of the session made of it.
  final String text;
  final String? retryId;
  final int draftRevision;
  final bool mayClearDraft;
  String? turnId;
  int? restoreRevision;
  ChatTurn? previousTurn;
  String? previousRestoredTurnId;
  ChatGeneration? operation;
  ModelExecutionPlan? plan;
  List<ChatMessage> messages = const [];
  SamplingParameters sampling = const SamplingParameters();

  /// The rules this turn runs under, for its reply.
  List<RegexRule> rules = const [];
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
      if (turn.id == turnId) return turn;
    }
    return null;
  }

  void replace(ChatTurn Function(ChatTurn) update) {
    final index = session.turns.indexWhere((turn) => turn.id == turnId);
    if (index >= 0) session.turns[index] = update(session.turns[index]);
  }

  void restoreDraft() {
    if (restoreRevision == session.draftRevision) {
      // A turn that stays is retried as it was kept, not rewritten again.
      final kept = turn;
      session.draft = kept?.userText ?? text;
      session.draftRevision++;
      session.restoredTurnId = kept?.id;
    }
  }
}
