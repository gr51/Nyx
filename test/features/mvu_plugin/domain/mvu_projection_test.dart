// 验证 MVU 投影重放、补丁原子应用与指令块剥离只在插件侧生效。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/mvu_plugin/domain/chat_mvu_state.dart';
import 'package:nyx/features/mvu_plugin/domain/mvu_patch_engine.dart';
import 'package:nyx/features/mvu_plugin/domain/mvu_reply_projection.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';

import '../../../support/chat_session_storage_fixture.dart';

void main() {
  group('MVU 投影', () {
    for (final key in ['mvuRange', 'mvuRanges']) {
      test('旧 $key 按选中候选重放且禁用不丢授权', () {
        final session = _legacySession(key);
        final preserved = ChatSessionMapper.encode(session.snapshot());
        expect(session.projectedChatVariables(), isEmpty);
        void enable() => ReplyVariableProjection.install(
          owner: 'test-legacy',
          sessionId: session.id,
          create: MvuReplyProjector.new,
          strip: stripMvuDirectives,
        );
        addTearDown(() => ReplyVariableProjection.uninstall('test-legacy'));
        enable();
        expect(session.projectedChatVariables()['score'], 2);
        session.updateTurn('turn-1', (turn) => turn.selectReply(1));
        expect(session.projectedChatVariables()['score'], 8);
        ReplyVariableProjection.uninstall('test-legacy');
        expect(session.projectedChatVariables(), isEmpty);
        session.updateTurn('turn-1', (turn) => turn.selectReply(0));
        expect(ChatSessionMapper.encode(session.snapshot()), preserved);
        enable();
        expect(session.projectedChatVariables()['score'], 2);
      });
    }

    test('双 swipe 往返、前缀变更与重复投影均从基础变量重放', () {
      final state = ChatMvuState();
      const base = <String, Object?>{'score': 1};
      final replies = [
        _reply("_.add('score', 2)"),
        _reply("_.add('score', 8)"),
      ];
      final tail = ChatTurn.withReplies(
        id: 'tail',
        userText: '',
        replies: [_reply("_.add('score', 10)")],
      );
      for (final selected in [0, 1, 0, 1, 1, 0]) {
        final turn = ChatTurn.withReplies(
          id: 'turn',
          userText: '',
          replies: replies,
          selectedReply: selected,
        );
        for (var repeat = 0; repeat < 2; repeat++) {
          expect(
            state.project(base: base, turns: [turn, tail])['score'],
            selected == 0 ? 13 : 19,
          );
        }
      }
      expect(state.project(base: base, turns: [tail])['score'], 11);
      expect(base, {'score': 1});
    });

    test('嵌套合并、JSON Pointer 删除及原子失败不污染基础变量', () {
      const engine = MvuPatchEngine();
      const base = <String, Object?>{
        'actor': {'hp': 3, 'name': 'A'},
      };
      final patch = engine.parse(
        '<UpdateVariable>'
        "_.assign('actor', {hp: 7, level: 2})</UpdateVariable>"
        '<UpdateVariable>[{"op":"remove","path":"/actor/name"}]</UpdateVariable>',
        turnId: 't',
        swipeIndex: 0,
      );
      expect(applyMvuPatch(base, patch, atomic: true).variables, {
        'actor': {'hp': 7, 'level': 2},
      });
      final invalid = engine.parse(
        "<UpdateVariable>_.set('actor.hp', 20);"
        "_.set('__proto__.polluted', true)</UpdateVariable>",
        turnId: 't',
        swipeIndex: 0,
      );
      expect(applyMvuPatch(base, invalid, atomic: true).variables, base);
      final malformed = engine.parse(
        '<UpdateVariable>/* unfinished</UpdateVariable>',
        turnId: 't',
        swipeIndex: 0,
      );
      expect(malformed.diagnostics, isNotEmpty);
      expect(stripMvuDirectives('text${'<UpdateVariable>' * 20000}'), 'text');
    });

    test('插件只在安装后提供投影与指令剥离', () {
      expect(ReplyVariableProjection.isInstalled, isFalse);
      final generation = ReplyVariableProjection.generation;
      ReplyVariableProjection.install(
        owner: 'test-mvu',
        sessionId: 'session-mvu',
        create: MvuReplyProjector.new,
        strip: stripMvuDirectives,
      );
      addTearDown(() => ReplyVariableProjection.uninstall('test-mvu'));
      expect(ReplyVariableProjection.generation, greaterThan(generation));
      expect(ReplyVariableProjection.isInstalled, isTrue);
      expect(ReplyVariableProjection.isInstalledFor('session-mvu'), isTrue);
      expect(ReplyVariableProjection.isInstalledFor('session-other'), isFalse);
      expect(
        ReplyVariableProjection.createProjector(sessionId: 'session-mvu'),
        isA<MvuReplyProjector>(),
      );
      expect(
        ReplyVariableProjection.createProjector(sessionId: 'session-other'),
        isNull,
      );
      expect(
        ReplyVariableProjection.stripDirectives(
          "a<UpdateVariable>_.set('x', 1)</UpdateVariable>b",
        ),
        'ab',
      );
      ReplyVariableProjection.uninstall('test-mvu');
      expect(ReplyVariableProjection.isInstalled, isFalse);
      expect(
        ReplyVariableProjection.createProjector(sessionId: 'session-mvu'),
        isNull,
      );
      expect(
        ReplyVariableProjection.stripDirectives(
          "a<UpdateVariable>_.set('x', 1)</UpdateVariable>b",
        ),
        "a<UpdateVariable>_.set('x', 1)</UpdateVariable>b",
      );
    });
  });
}

ChatSession _legacySession(String key) {
  final replies = [_reply("_.set('score', 2)"), _reply("_.set('score', 8)")];
  final document = ChatSessionMapper.encode(
    storageSnapshot(
      turns: [
        ChatTurn.withReplies(id: 'turn-1', userText: '', replies: replies),
      ],
    ),
  );
  final states = (document['turnLinks'] as List).single['replyStates'] as List;
  if (key == 'mvuRange') {
    for (final state in states) {
      state[key] = (state.remove('mvuRanges') as List).single;
    }
  }
  return ChatSession.fromSnapshot(
    ChatSessionMapper.decode(
      utf8.encode(jsonEncode(document)),
      fileId: 'session-synthetic-1',
    ),
  );
}

ChatReply _reply(String commands) {
  final text = '<UpdateVariable>$commands</UpdateVariable>';
  return ChatReply(
    text: text,
    status: ChatTurnStatus.complete,
    variableReleaseRanges: [(start: 0, end: text.length)],
  );
}
