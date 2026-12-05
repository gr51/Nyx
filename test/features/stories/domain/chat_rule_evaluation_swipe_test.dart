// 验证通用规则覆盖随选中回复隔离、完成事件幂等与冷恢复。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/rules/domain/models/rule_prompt_contribution.dart';
import 'package:nyx/features/rules/domain/models/variable_schema.dart';
import 'package:nyx/features/rules/domain/services/rule_preset_templates.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/mvu_plugin/domain/mvu_reply_projection.dart';
import 'package:nyx/features/stories/domain/services/chat_rule_evaluation.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';
import 'package:nyx/features/stories/domain/models/variable_address.dart';
import 'package:nyx/features/stories/domain/models/variable_snapshot.dart';
import 'package:nyx/features/stories/domain/models/variable_values.dart';

final _rpg = RulePresetTemplates.all
    .singleWhere((item) => item.id == 'preset_rpg_status')
    .pack;
final _affection = RulePresetTemplates.all
    .singleWhere((item) => item.id == 'preset_affection_stages')
    .pack;
final _turnTime = RulePresetTemplates.all
    .singleWhere((item) => item.id == 'preset_turn_time')
    .pack;
final _pack = _rpg.copyWith(
  variableSchema: VariableSchemaSet(
    id: 'rpg-affection-schema',
    fields: [
      ..._rpg.variableSchema.fields,
      ..._affection.variableSchema.fields,
    ],
  ),
  rules: [..._rpg.rules, ..._affection.rules],
);

const _counterPack = RulePack(
  id: 'counter',
  name: '回合结算',
  variableSchema: VariableSchemaSet(id: 'counter-schema'),
  rules: [
    RuleDefinition(
      id: 'before',
      name: '发送前计数',
      trigger: RuleTriggerEvent.beforeSend,
      actions: [RuleAction.incrementVariable(key: 'beforeCount')],
    ),
    RuleDefinition(
      id: 'complete',
      name: '完成计数',
      trigger: RuleTriggerEvent.afterReply,
      actions: [RuleAction.incrementVariable(key: 'completeCount')],
    ),
  ],
);

void main() {
  // 规则钳位针对 MVU 投影后的变量；投影由第一方插件提供，这里显式安装。
  setUpAll(() {
    ReplyVariableProjection.install(
      owner: 'test-mvu',
      sessionId: 'session-rule-swipes',
      create: MvuReplyProjector.new,
      strip: stripMvuDirectives,
    );
  });
  tearDownAll(() => ReplyVariableProjection.uninstall('test-mvu'));

  test('两条 MVU swipe 的规则钳位与提示按选择切换，冷恢复仍隔离', () {
    var session = _session({'affection': 99, 'hp': 88});
    final first = _before(session, _pack);
    _begin(session, 'turn-1');
    _finish(
      session,
      r'<UpdateVariable>_.set("affection", 20); _.set("hp", 11);</UpdateVariable>',
    );
    first.complete(session, session.turns.last);

    final second = _before(session, _pack, beforeTurnId: 'turn-1');
    _regenerate(session);
    _finish(
      session,
      r'<UpdateVariable>_.set("affection", 140); _.set("hp", 60);</UpdateVariable>',
    );
    second.complete(session, session.turns.last);
    expect(_rootVariables(session)['affection'], 100);

    for (var restore = 0; restore < 2; restore++) {
      session.updateTurn(session.turns[0].id, (turn) => turn.selectReply(0));
      final unchanged = ChatSessionMapper.encode(session.snapshot());
      final swipe0 = _before(session, _pack);
      expect(session.projectedChatVariables()['affection'], 20);
      expect(swipe0.before.variables['affection'], 20);
      expect(swipe0.before.variables['hp'], 11);
      expect(_promptValues(session, swipe0)['affection'], 20);
      expect(swipe0.systemText(RulePromptPosition.afterSystem), contains('陌生'));
      expect(
        swipe0.systemText(RulePromptPosition.afterSystem),
        contains('当前生命值已不高于上限的 30%'),
      );
      expect(
        ChatSessionMapper.encode(session.snapshot()),
        unchanged,
        reason: '提示预览不能改写会话规则状态',
      );

      session.updateTurn(session.turns[0].id, (turn) => turn.selectReply(1));
      final swipe1 = _before(session, _pack);
      expect(session.projectedChatVariables()['affection'], 140);
      expect(swipe1.before.variables['affection'], 100);
      expect(swipe1.before.variables['hp'], 60);
      expect(_promptValues(session, swipe1)['affection'], 100);
      expect(swipe1.systemText(RulePromptPosition.afterSystem), contains('亲密'));
      expect(
        swipe1.systemText(RulePromptPosition.afterSystem),
        isNot(contains('当前生命值已不高于上限的 30%')),
      );
      session = ChatSession.fromSnapshot(
        ChatSessionMapper.decode(
          utf8.encode(jsonEncode(ChatSessionMapper.encode(session.snapshot()))),
          fileId: session.id,
        ),
      );
    }
  });

  test('未启用 MVU 的会话不读取其他会话的投影', () {
    final enabled = _session({});
    final disabled = _session({}, id: 'session-without-mvu');
    for (final session in [enabled, disabled]) {
      _begin(session, 'turn-1');
      _finish(session, r'<UpdateVariable>_.set("hp", 11);</UpdateVariable>');
    }
    expect(
      enabled.turns.single.replies.single.variableReleaseRanges,
      isNotEmpty,
    );
    expect(enabled.projectedChatVariables()['hp'], 11);
    expect(disabled.turns.single.replies.single.variableReleaseRanges, isEmpty);
    expect(disabled.projectedChatVariables(), isEmpty);
  });

  test('同一 swipe 重复完成不重复结算，重生成从父路径各自结算一次', () {
    final session = _session({});
    final first = _before(session, _counterPack);
    _begin(session, 'turn-1');
    _finish(session, '第一条回复');
    first.complete(session, session.turns.last);
    expect(_rootVariables(session), {'beforeCount': 1, 'completeCount': 1});
    final saved = ChatSessionMapper.encode(session.snapshot());
    first.complete(session, session.turns.last);
    _before(session, _counterPack).complete(session, session.turns.last);
    expect(ChatSessionMapper.encode(session.snapshot()), saved);

    final second = _before(session, _counterPack, beforeTurnId: 'turn-1');
    _regenerate(session);
    _finish(session, '第二条回复');
    second.complete(session, session.turns.last);
    expect(_rootVariables(session), {
      'beforeCount': 1,
      'completeCount': 1,
    }, reason: '重生成不能叠加另一条候选的发送前与完成计数');
    final regenerated = ChatSessionMapper.encode(session.snapshot());
    second.complete(session, session.turns.last);
    expect(ChatSessionMapper.encode(session.snapshot()), regenerated);

    final next = _before(session, _counterPack);
    _begin(session, 'turn-2');
    _finish(session, '下一回合');
    next.complete(session, session.turns.last);
    expect(_rootVariables(session), {'beforeCount': 2, 'completeCount': 2});
    session.updateTurn(session.turns[0].id, (turn) => turn.selectReply(0));
    expect(
      _before(session, _counterPack).before.variables['completeCount'],
      1,
      reason: '较早轮切换候选后，不沿用另一条历史路径的后续结算',
    );
    session.updateTurn(session.turns[0].id, (turn) => turn.selectReply(1));
    expect(_before(session, _counterPack).before.variables['completeCount'], 2);
  });

  test('新回合 MVU 更新覆盖上一回合规则钳位', () {
    final session = _session({'affection': 99});
    final first = _before(session, _pack);
    _begin(session, 'turn-1');
    _finish(
      session,
      r'<UpdateVariable>_.set("affection", 140);</UpdateVariable>',
    );
    first.complete(session, session.turns.last);
    final next = _before(session, _pack);
    expect(next.before.variables['affection'], 100);
    _begin(session, 'turn-2');
    _finish(
      session,
      r'<UpdateVariable>_.set("affection", 20);</UpdateVariable>',
    );
    next.complete(session, session.turns.last);
    expect(_before(session, _pack).before.variables['affection'], 20);
    expect(_promptValues(session, _before(session, _pack))['affection'], 20);
  });

  test('真实 complete 仅在回复完成后推进通用回合与时间预设', () {
    final session = _session({'turnCount': 2, 'elapsedMinutes': 10});
    final evaluation = _before(session, _turnTime);
    _begin(session, 'turn-1');
    final unchanged = ChatSessionMapper.encode(session.snapshot());
    evaluation.complete(session, session.turns.last);
    expect(
      ChatSessionMapper.encode(session.snapshot()),
      unchanged,
      reason: '生成中不能推进回合',
    );
    _finish(session, '旅途继续。');
    evaluation.complete(session, session.turns.last);
    expect(_rootVariables(session)['turnCount'], 3);
    final next = _before(session, _turnTime);
    expect(next.before.variables['elapsedMinutes'], 15);
    expect(_promptValues(session, next)['turnCount'], 3);
    expect(
      session.messageStream.chatVariables['turnCount'],
      2,
      reason: '规则结果不能污染 MVU 重放的基础变量',
    );
  });

  test('通用回合与时间结算按 swipe 隔离，不叠加其他候选', () {
    final session = _session({'turnCount': 2, 'elapsedMinutes': 10});
    final first = _before(session, _turnTime);
    _begin(session, 'turn-1');
    _finish(session, '沿着河岸前行。');
    first.complete(session, session.turns.last);
    final second = _before(session, _turnTime, beforeTurnId: 'turn-1');
    _regenerate(session);
    _finish(
      session,
      r'<UpdateVariable>_.set("elapsedMinutes", 20);</UpdateVariable>',
    );
    second.complete(session, session.turns.last);
    expect(_before(session, _turnTime).before.variables['turnCount'], 3);
    expect(_before(session, _turnTime).before.variables['elapsedMinutes'], 25);
    session.updateTurn(session.turns[0].id, (turn) => turn.selectReply(0));
    expect(_before(session, _turnTime).before.variables['turnCount'], 3);
    expect(_before(session, _turnTime).before.variables['elapsedMinutes'], 15);
  });

  test('旧会话级覆盖与 onceIds 兼容迁移到候选状态', () {
    final session = _session(
      {},
      legacy: {
        'variables': {'beforeCount': 4, 'completeCount': 4},
        'onceIds': ['existing-once'],
      },
    );
    final evaluation = _before(session, _counterPack);
    expect(evaluation.before.variables['beforeCount'], 5);
    _begin(session, 'turn-1');
    _finish(session, '继续旧存档');
    evaluation.complete(session, session.turns.last);
    expect(_rootVariables(session), {'beforeCount': 5, 'completeCount': 5});
    final state =
        session.messageStream.chatMetadata[ChatRuleEvaluation.metadataKey]
            as Map<String, Object?>;
    expect(state['onceIds'], contains('existing-once'));
    final restored = ChatSession.fromSnapshot(
      ChatSessionMapper.decode(
        utf8.encode(jsonEncode(ChatSessionMapper.encode(session.snapshot()))),
        fileId: session.id,
      ),
    );
    expect(
      _before(restored, _counterPack).before.variables['completeCount'],
      5,
    );
  });
}

ChatSession _session(
  Map<String, Object?> variables, {
  Map<String, Object?>? legacy,
  String id = 'session-rule-swipes',
}) {
  final session = ChatSession(
    const CharacterCard(
      id: 'rule-character',
      name: '沈青',
      description: '',
      openingMessage: '',
      tags: [],
    ),
    id: id,
    now: DateTime.utc(2026, 11, 28),
  );
  session.replaceMessageStream(
    ChatMessageStream(
      messages: const [],
      chatMetadata: {
        'variables': variables,
        ChatRuleEvaluation.metadataKey: ?legacy,
      },
    ),
  );
  return session;
}

VariableSnapshot _snapshot(ChatSession session, {String? beforeTurnId}) =>
    VariableSnapshot.fromValues(
      revision: session.revision,
      values: {
        VariableAddress.chat(session.id): VariableValues(
          session.projectedChatVariables(beforeTurnId: beforeTurnId),
        ),
      },
    );

ChatRuleEvaluation _before(
  ChatSession session,
  RulePack pack, {
  String? beforeTurnId,
}) => ChatRuleEvaluation.beforeSend(
  pack: pack,
  session: session,
  snapshot: _snapshot(session, beforeTurnId: beforeTurnId),
  text: '继续旅途',
  swipeIndex: session.turns.lastOrNull?.selectedReply ?? 0,
);

Map<String, Object?> _promptValues(
  ChatSession session,
  ChatRuleEvaluation evaluation,
) => evaluation
    .promptSnapshot(_snapshot(session), session.id)
    .values[VariableAddress.chat(session.id)]!
    .entries;

Map<String, Object?> _rootVariables(ChatSession session) =>
    (session.messageStream.chatMetadata[ChatRuleEvaluation.metadataKey]
            as Map<String, Object?>)['variables']
        as Map<String, Object?>;

void _begin(ChatSession session, String turnId) =>
    session.appendTurn(ChatTurn(id: turnId, userText: '继续旅途'));

void _regenerate(ChatSession session) {
  final last = session.turns.last;
  session.updateTurn(last.id, (turn) => turn.appendReply(const ChatReply()));
}

void _finish(ChatSession session, String text) {
  final turn = session.turns.last.withReply(
    text: text,
    status: ChatTurnStatus.complete,
  );
  session.updateTurn(turn.id, (_) => turn);
  session.releaseReplyVariables(turn, prefix: '');
}
