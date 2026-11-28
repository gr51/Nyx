// 验证变量候选归属、消息 API、提示注入与宏模板边界。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/domain/services/template_evaluator.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_request.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/chat_generation_prompt_planner.dart';
import 'package:nyx/features/stories/domain/services/chat_prompt_injection_registry.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_failure.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_host_port.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_patch.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_planner.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_query.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_view_source.dart';
import 'package:nyx/features/stories/domain/variables/chat_mvu_state.dart';
import 'package:nyx/features/stories/domain/variables/mvu_patch_engine.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_macro_resolver.dart';
import 'package:nyx/features/stories/domain/variables/variable_store.dart';

const _session = 'closure-session';

void main() {
  group('MVU 与作用域', () {
    test('双 swipe 往返、前缀变更与重复投影均从基础变量重放', () {
      final state = ChatMvuState();
      const base = <String, Object?>{'score': 1};
      final replies = [_reply("_.add('score', 2)"), _reply("_.add('score', 8)")];
      final tail = ChatTurn.withReplies(id: 'tail', userText: '',
        replies: [_reply("_.add('score', 10)")]);
      for (final selected in [0, 1, 0, 1, 1, 0]) {
        final turn = ChatTurn.withReplies(id: 'turn', userText: '',
          replies: replies, selectedReply: selected);
        for (var repeat = 0; repeat < 2; repeat++) {
          expect(state.project(base: base, turns: [turn, tail])['score'],
            selected == 0 ? 13 : 19);
        }
      }
      expect(state.project(base: base, turns: [tail])['score'], 11);
      expect(base, {'score': 1});
    });

    test('嵌套合并、JSON Pointer 删除及原子失败不污染基础变量', () {
      const engine = MvuPatchEngine();
      const base = <String, Object?>{'actor': {'hp': 3, 'name': 'A'}};
      final patch = engine.parse('<UpdateVariable>'
        "_.assign('actor', {hp: 7, level: 2})</UpdateVariable>"
        '<UpdateVariable>[{"op":"remove","path":"/actor/name"}]</UpdateVariable>',
        turnId: 't', swipeIndex: 0);
      expect(applyMvuPatch(base, patch, atomic: true).variables,
        {'actor': {'hp': 7, 'level': 2}});
      final invalid = engine.parse("<UpdateVariable>_.set('actor.hp', 20);"
        "_.set('__proto__.polluted', true)</UpdateVariable>", turnId: 't', swipeIndex: 0);
      expect(applyMvuPatch(base, invalid, atomic: true).variables, base);
      final malformed = engine.parse('<UpdateVariable>/* unfinished</UpdateVariable>',
        turnId: 't', swipeIndex: 0);
      expect(malformed.diagnostics, isNotEmpty);
      expect(MvuPatchEngine.stripMvuBlocks('text${'<UpdateVariable>' * 20000}'), 'text');
    });

    test('全作用域与 swipe 写入独立，原型污染键在嵌套值及路径统一拒绝', () async {
      final writer = _Writer();
      final store = VariableStore(snapshot: VariableSnapshot(revision: 0,
        values: {VariableAddress.global(): {'g': 'G'},
          VariableAddress.character('c'): {'c': 'C'},
          VariableAddress.chat(_session): {'chat': 'S'}}), writer: writer);
      VariableAddress address(int swipe) => VariableAddress.message(
        chatId: _session, messageId: 'message', swipeId: swipe);
      store.set(address(0), 'hp', 4);
      store.set(address(1), 'hp', 9);
      expect(store.mergedMessage(characterId: 'c', chatId: _session,
        messageId: 'message', swipeId: 0), {'g': 'G', 'c': 'C', 'chat': 'S', 'hp': 4});
      expect(store.get(address(1), 'hp'), 9);
      for (final key in ['__proto__', 'constructor', 'prototype']) {
        expect(() => store.set(address(0), 'nested', {key: true}),
          throwsA(isA<ChatSessionFailure>()));
        expect(() => VariableStore.valueAtPath({}, 'nested.$key'),
          throwsA(isA<ChatSessionFailure>()));
      }
      expect(await store.flush(), isTrue);
      expect(writer.operations.map((op) => op.address), [address(0), address(1)]);
      expect(writer.operations.map((op) => op.expectedRevision), [0, 1]);
    });
  });

  group('Message API 与 Prompt', () {
    test('稳定 ID 在重排后仍准确编辑、隐藏和切换独立变量候选', () {
      final planner = MessageApiPlanner(projection: _Projection());
      final before = ChatMessageStream(messages: [_record('msg-a'), _record('msg-b')]);
      final source = _view(before);
      final rotated = planner.rotate(before, viewSource: source, begin: 0, middle: 1, end: 2);
      final edited = planner.setByStableId(rotated.after,
        {'msg-a': MessageApiPatch(messageId: 0, hidden: true, swipeId: 1, message: 'edited')},
        viewSource: rotated.afterViewSource);
      final match = const MessageApiQuery(stableId: 'msg-a').select(edited.after,
        edited.afterViewSource).single;
      expect(match.messageId, 1);
      expect(match.record.mes, 'edited');
      expect(match.record.hidden, isTrue);
      expect(match.record.selectedVariables, {'hp': 9});
      final selected = planner.setByStableId(edited.after,
        {'msg-a': MessageApiPatch(messageId: 100, swipeId: 0)}, viewSource: edited.afterViewSource);
      expect(selected.after.messages.last.selectedVariables, {'hp': 4});
      expect(selected.after.messages.first, same(before.messages.last));
      expect(() => planner.setByStableId(selected.after,
        {'missing': MessageApiPatch(messageId: 0)}, viewSource: selected.afterViewSource),
        throwsA(isA<MessageApiFailure>()));
      final deleted = planner.deleteByStableId(selected.after, ['msg-a'],
        viewSource: selected.afterViewSource);
      expect(deleted.after.messages.single.id, 'msg-b');
    });

    test('注入按位置深度优先级稳定排序，ephemeral 仅消费接受的注册版本', () {
      final registry = ChatPromptInjectionRegistry();
      ChatPromptInjection injection(String id, ChatInjectionPosition position,
          {int depth = 0}) => ChatPromptInjection(id: id, role: ChatMessageRole.system,
        content: id, position: position, depth: depth, once: true);
      final slow = injection('slow', ChatInjectionPosition.before);
      final fast = injection('fast', ChatInjectionPosition.before);
      final middle = injection('middle', ChatInjectionPosition.atDepth, depth: 1);
      final after = injection('after', ChatInjectionPosition.after);
      registry.inject('turn', [slow, fast, middle, after], priorities: {'fast': -1});
      final accepted = registry.snapshot('turn');
      final messages = const ChatGenerationPromptPlanner().assemble(messages: const [
        ChatMessage(role: ChatMessageRole.user, content: 'user'),
        ChatMessage(role: ChatMessageRole.assistant, content: 'assistant'),
      ], request: ChatGenerationRequest(), registered: accepted);
      expect(messages.map((message) => message.content),
        ['fast', 'slow', 'user', 'middle', 'assistant', 'after']);
      registry.inject('other', [slow]);
      registry.inject('turn', [slow]); // 同一 const/对象也代表一次新的注册。
      registry.consume('other', accepted);
      expect(registry.snapshot('other'), [slow]);
      registry.consume('turn', accepted);
      expect(registry.snapshot('turn'), [slow]);
      registry.consume('turn', registry.snapshot('turn'));
      expect(registry.snapshot('turn'), isEmpty);
    });
  });

  group('高频宏与模板边界', () {
    test('ST 名称、变量、global、lastMessageId、lastMessage 与骰子宏', () {
      final store = VariableStore(snapshot: VariableSnapshot(revision: 0,
        values: {VariableAddress.global(): {'world': 'W'},
          VariableAddress.chat(_session): {'hp': 2}}), writer: _Writer());
      final resolver = VariableMacroResolver(store: store, chatId: _session, allowWrites: true);
      final context = MacroContext(charName: '角色', userName: '用户',
        values: {'lastmessageid': '7', MacroValue.lastMessage: 'last'});
      expect(expandMacros('{{char}}/{{user}}/{{setvar::hp::9}}{{getvar::hp}}/'
        '{{getglobalvar::world}}/{{lastMessageId}}/{{lastMessage}}/{{roll:2d1+3}}',
        context, variables: resolver), '角色/用户/9/W/7/last/5');
      expect(expandMacros('{{lastMessageId}}', MacroContext(charName: 'x')), '');
      expect(expandMacros('{{getvar::missing}}', context, variables: resolver), '');
      expect(expandMacros('{{get_message_variable::hp}}', context,
        variables: VariableMacroResolver(store: store, chatId: _session)),
        '{{get_message_variable::hp}}');
    });

    test('宏递归和输出预算受限，长换行与未闭合输入可安全处理', () {
      final context = MacroContext(charName: 'A', values: {'description': '{{description}}'});
      expect(expandMacros('{{description}}', context), '');
      final lines = '${'\n' * 100000}{{char}}';
      expect(expandMacros(lines, context), '${'\n' * 100000}A');
      final nested = '${'{{unknown::' * 1000}{{char}}${'}}' * 1000}';
      expect(expandMacros(nested, context).length, lessThanOrEqualTo(nested.length));
      expect(expandMacros('{{outlet::x}}', context, outlets: {'x': 'a' * (2 * 1024 * 1024)}),
        '{{outlet::x}}');
      expect(expandMacros('a\n{{trim}}\r\n\n{{trim}}\nb', context), 'ab');
    });

    test('世界书插槽保留内部宏展开、空白与递归保护', () {
      final context = MacroContext(charName: '角色', userName: '用户');
      expect(expandMacros('{{outlet::lore}}', context,
        outlets: {'lore': ' {{char}}遇到<user>\n'}), ' 角色遇到用户\n');
      expect(expandMacros('{{outlet::loop}}', context,
        outlets: {'loop': '{{outlet::loop}}'}), '');
    });

    test('条件模板缺失变量为空，超深与不支持语法原样回退且不泄漏数据', () {
      const evaluator = TemplateEvaluator();
      expect(evaluator.evaluate('<% if (getvar("hp") >= 5) { %>ok:<%= name %>'
        '<% } else { %>low<% } %>|<%= missing %>', {'hp': 6, 'name': '<A>'}),
        'ok:&lt;A&gt;|');
      final nested = '${'<% if (true) { %>' * 1000}x${'<% } %>' * 1000}';
      expect(const TemplateEvaluator(maxNesting: 1000000).evaluate(nested, {}), nested);
      const unsafe = '<%= constructor %>';
      expect(evaluator.evaluate(unsafe, {'secret': 'DO_NOT_LEAK'}), unsafe);
    });
  });
}

ChatReply _reply(String commands) {
  final text = '<UpdateVariable>$commands</UpdateVariable>';
  return ChatReply(text: text, status: ChatTurnStatus.complete,
    mvuRanges: [(start: 0, end: text.length)]);
}

class _Writer implements VariableWritePort {
  final operations = <VariableWriteOperation>[];
  @override
  Future<int?> write({required int expectedRevision,
    required VariableWriteOperation operation}) async {
    operations.add(operation);
    return expectedRevision + 1;
  }
}

class _Projection implements MessageApiProjectionPort {
  @override
  ChatMessageStream rebuild({required ChatMessageStream before,
    required List<ChatMessageRecord> messages}) => ChatMessageStream(messages: messages,
      chatMetadata: before.chatMetadata, characterVariables: before.characterVariables);
}

ChatMessageRecord _record(String id) => ChatMessageRecord(id: id,
  role: ChatMessageRole.assistant, name: 'A', hidden: false, mes: 'first',
  swipes: ['first', 'second'], swipeId: 0, variables: const [{'hp': 4}, {'hp': 9}],
  createdAt: DateTime.utc(2026));

MessageApiViewSource _view(ChatMessageStream stream) => MessageApiViewSource({
  for (final record in stream.messages) record.id: MessageApiViewMetadata(
    envelopeExtra: const {}, swipeInfoPresence: const [
      MessageApiSwipeInfoPresence.absent, MessageApiSwipeInfoPresence.absent]),
}, completeCandidateSet: true);
