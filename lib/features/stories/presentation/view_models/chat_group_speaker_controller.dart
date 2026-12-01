// 按群聊模式准备本轮发言者：重试沿用原发言者，手动覆盖按模式消费，其余按规则抽签。
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/domain/services/chat_worldbook_tokenizer_provider.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_group.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_group_speaker_selector.dart';
import '../../domain/services/chat_route_allocation.dart';
import '../../domain/services/chat_usage_purpose.dart';
import 'chat_generation_attempt.dart';

final class ChatGroupSpeakerController {
  ChatGroupSpeakerController({
    required ChatGenerationRepository repository,
    required ChatWorldbookTokenizerProvider tokenizerProvider,
    required bool Function(ChatGenerationAttempt attempt) isCurrent,
    required Future<bool> Function(ChatSession session) saveSession,
    required void Function() notify,
    required ModelTarget? Function(
      ModelConfiguration configuration,
      ChatSession session,
    )
    decisionTarget,
  }) : _repository = repository,
       _tokenizerProvider = tokenizerProvider,
       _isCurrent = isCurrent,
       _saveSession = saveSession,
       _notify = notify,
       _decisionTarget = decisionTarget;

  final ChatGenerationRepository _repository;
  final ChatWorldbookTokenizerProvider _tokenizerProvider;
  final bool Function(ChatGenerationAttempt attempt) _isCurrent;
  final Future<bool> Function(ChatSession session) _saveSession;
  final void Function() _notify;
  final ModelTarget? Function(
    ModelConfiguration configuration,
    ChatSession session,
  )
  _decisionTarget;

  ChatGroupSpeakerSelector? _selector;

  Future<void> prepare(
    ChatGenerationAttempt attempt,
    ChatTurn? previous,
    ModelConfiguration configuration,
  ) async {
    final session = attempt.session;
    final group = session.group;
    if (group == null || attempt.isImpersonation) return;
    ChatGroupMember? member;
    // 重试、替代和续写保留原楼层发言者，不重新抽签。
    if (previous != null) {
      for (final link in session.messageStream.turnLinks) {
        if (link.state.id != previous.id) continue;
        final record = session.messageStream.messageAt(
          session.messageStream.indexOfId(link.assistantMessageId),
        );
        member = group.member(
          record == null ? null : ChatGroupSpeaker.of(record),
        );
        if (member == null || !member.canSpeak) {
          throw const ChatFailure(ChatFailureKind.resourcesUnavailable);
        }
        session.pendingGroupSpeaker = member;
        return;
      }
    }
    // 用户在输入框旁指定的人选优先；手动模式下保持，其他模式只用一轮。
    member = group.manualSpeaker;
    if (member != null && group.turnMode != ChatGroupTurnMode.manual) {
      session.group = group.withManualSpeaker(null);
    } else if (member == null) {
      switch (group.turnMode) {
        case ChatGroupTurnMode.manual:
          break;
        case ChatGroupTurnMode.roundRobin:
          member = group.nextSpeaker(lastSpeakerId: session.lastGroupSpeakerId);
        case ChatGroupTurnMode.modelPicks:
          member = await _pick(attempt, group, configuration);
      }
    }
    if (!_isCurrent(attempt)) return;
    if (member == null || !member.canSpeak) {
      throw const ChatFailure(ChatFailureKind.resourcesUnavailable);
    }
    session.pendingGroupSpeaker = member;
    _notify();
  }

  void cancelSelection() {
    _selector?.cancel();
    _selector = null;
  }

  Future<ChatGroupMember?> _pick(
    ChatGenerationAttempt attempt,
    ChatGroup group,
    ModelConfiguration configuration,
  ) async {
    final candidates = group.modelCandidates;
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.single;
    final session = attempt.session;
    // 小请求前也确认会话可持久化；失败不得发出付费网络请求。
    if (!await _saveSession(session) || !_isCurrent(attempt)) {
      throw const ChatFailure(ChatFailureKind.resourcesUnavailable);
    }
    final allocation = ChatRouteAllocation.prepare(
      configuration: configuration.select(
        _decisionTarget(configuration, session),
      ),
      cursors: session.routingCursors,
      tokenizerProvider: _tokenizerProvider,
    );
    ChatGroupMember? selected;
    if (allocation != null) {
      final selector = ChatGroupSpeakerSelector(_repository);
      _selector = selector;
      try {
        selected = await runWithUsagePurpose(
          UsagePurpose.chat,
          () => selector.select(
            connection: allocation.plan.candidates.first.connection,
            candidates: candidates,
            recentLines: _selectionLines(session, attempt.text),
          ),
        );
      } finally {
        if (identical(_selector, selector)) _selector = null;
      }
    }
    if (!_isCurrent(attempt)) return null;
    // 选人失败、非法结果或取消都不冒充成功，也不静默改用任意角色。
    return selected;
  }

  List<String> _selectionLines(ChatSession session, String input) {
    final records = session.messageStream.messages
        .where((message) => !message.hidden && message.mes.trim().isNotEmpty)
        .toList();
    final start = (records.length - 8).clamp(0, records.length);
    String short(String text) =>
        text.length <= 1000 ? text : text.substring(0, 1000);
    return [
      for (final message in records.skip(start))
        '${message.name}: ${short(message.mes)}',
      if (input.trim().isNotEmpty)
        '${session.persona?.name ?? 'User'}: ${short(input)}',
    ];
  }
}
