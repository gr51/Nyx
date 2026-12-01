// 验证召回去重、注入深度、词元预算，以及真实请求装配不会为召回牺牲已有历史。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/token_estimator.dart';
import 'package:nyx/features/memory/domain/models/memory_vector_chunk.dart';
import 'package:nyx/features/memory/domain/models/memory_vector_settings.dart';
import 'package:nyx/features/memory/domain/services/memory_recall_injector.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/services/chat_turn_planner.dart';
import 'package:nyx/features/stories/domain/services/chat_request_byte_estimator.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_request_assembly.dart';

import '../support/memory_vector_fixtures.dart';

MemoryRecallHit hit(
  String id,
  String text, {
  MemorySourceKind kind = MemorySourceKind.message,
  int order = 0,
}) => MemoryRecallHit(
  chunk: vectorChunk(id, text, kind: kind, order: order),
  score: .9,
);

void main() {
  const injector = MemoryRecallInjector();
  test('排除上下文已有消息并去重，摘要在前、消息按原文顺序排列', () {
    final early = hit('early', '早期往事', order: 1);
    final note = injector.build(
      hits: [
        hit('current', '当前正文'),
        hit('late', '后来往事', order: 9),
        early,
        early,
        hit('summary', '关键摘要', kind: MemorySourceKind.summary),
      ],
      contextTexts: ['包含当前正文的上下文'],
      topK: 4,
      maxTokens: 600,
      depth: 3,
      role: PromptRole.user,
    )!;
    expect(note.text, isNot(contains('当前正文')));
    expect('早期往事'.allMatches(note.text), hasLength(1));
    expect(note.text.indexOf('关键摘要'), lessThan(note.text.indexOf('早期往事')));
    expect(note.text.indexOf('早期往事'), lessThan(note.text.indexOf('后来往事')));
    expect(note.depth, 3);
    expect(note.role, PromptRole.user);
  });

  test('长片段放不下时让位短片段，最终整段不超过词元预算', () {
    final note = injector.build(
      hits: [hit('long', List.filled(200, '长').join()), hit('short', '短记忆')],
      contextTexts: [],
      topK: 4,
      maxTokens: 50,
      depth: 4,
      role: PromptRole.system,
    )!;
    expect(note.text, contains('短记忆'));
    expect(note.text, isNot(contains('长长')));
    expect(estimateTokens(note.text), lessThanOrEqualTo(50));
  });

  test('空命中、零预算、连标题也放不下时不注入', () {
    for (final maxTokens in [0, 1]) {
      expect(
        injector.build(
          hits: [hit('a', '旧记忆')],
          contextTexts: [],
          topK: 4,
          maxTokens: maxTokens,
          depth: 4,
          role: PromptRole.system,
        ),
        isNull,
      );
    }
    expect(
      injector.build(
        hits: [],
        contextTexts: [],
        topK: 4,
        maxTokens: 600,
        depth: 4,
        role: PromptRole.system,
      ),
      isNull,
    );
  });

  test('top-K 在排除已在历史中的片段后计数', () {
    final note = injector.build(
      hits: [hit('a', '重复正文'), hit('b', '第一条'), hit('c', '第二条')],
      contextTexts: ['重复正文'],
      topK: 1,
      maxTokens: 600,
      depth: 4,
      role: PromptRole.system,
    )!;
    expect(note.text, contains('第一条'));
    expect(note.text, isNot(contains('第二条')));
  });

  final plan = ChatTurnPlan.plain(const [
    ChatMessage(role: ChatMessageRole.user, content: '保留的用户历史'),
    ChatMessage(role: ChatMessageRole.assistant, content: '保留的角色历史'),
    ChatMessage(role: ChatMessageRole.user, content: '本轮问题'),
  ]);
  MemoryRecallCandidates candidates(String text) => MemoryRecallCandidates(
    hits: [hit('old', text)],
    settings: const MemoryVectorSettings(),
    depth: 1,
    role: PromptRole.system,
  );

  test('真实请求预算充足时包含召回，完整保留历史和当前输入', () {
    final result = assembleBudgetedChatTurnRequest(
      session: vectorSession(),
      compiled: plan,
      recall: candidates('窗外旧约定'),
      defaultReplyTokens: 0,
    );
    expect(
      result.messages.any((message) => message.content.contains('窗外旧约定')),
      isTrue,
    );
    expect(result.keptHistoryMessages, plan.messages.length);
    expect(result.messages.last.content, contains('本轮问题'));
  });

  test('召回不得通过裁剪原有历史挤入预算', () {
    final baseline = assembleBudgetedChatTurnRequest(
      session: vectorSession(),
      compiled: plan,
      defaultReplyTokens: 0,
    );
    final result = assembleBudgetedChatTurnRequest(
      session: vectorSession(),
      compiled: plan,
      recall: candidates('窗外旧约定'),
      sessionContextTokens: baseline.estimatedTokens,
      defaultReplyTokens: 0,
    );
    expect(result.budgetExceeded, isFalse);
    expect(result.keptHistoryMessages, baseline.keptHistoryMessages);
    expect(
      result.messages.any((message) => message.content.contains('窗外旧约定')),
      isFalse,
    );
  });

  test('传输字节预算不足时召回整体退出，原请求仍可发送', () {
    final baseline = assembleBudgetedChatTurnRequest(
      session: vectorSession(),
      compiled: plan,
      defaultReplyTokens: 0,
    );
    final result = assembleBudgetedChatTurnRequest(
      session: vectorSession(),
      compiled: plan,
      recall: candidates(List.filled(150, '往事').join()),
      maxRequestBytes: estimateChatRequestBytes(baseline.messages),
      defaultReplyTokens: 0,
    );
    expect(result.budgetExceeded, isFalse);
    expect(result.keptHistoryMessages, baseline.keptHistoryMessages);
    expect(
      result.messages.any((message) => message.content.contains('往事')),
      isFalse,
    );
  });
}
