// 验证上下文词元与字节预算裁剪顺序：先裁示例、再裁最早历史，绝不丢弃当前输入并在不可满足时显式报错。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_request_budget.dart';
import 'package:nyx/features/stories/domain/services/chat_budget_assembler.dart';

import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../../../support/chat_session_storage_fixture.dart';

CharacterCard _cardWithExamples(String examples) {
  final base = storageCharacter();
  return CharacterCard(
    id: base.id,
    name: base.name,
    description: base.description,
    personality: base.personality,
    scenario: base.scenario,
    openingMessage: base.openingMessage,
    tags: base.tags,
    format: base.format,
    source: base.source,
    hasLorebook: base.hasLorebook,
    messageExample: examples,
  );
}

void main() {
  final preset = Preset(
    id: 'p1',
    name: '测试预设',
    prompts: standardPresetPrompts(),
    contextTokens: 512,
  );

  test('prunes example blocks before dropping conversation history', () {
    final card = _cardWithExamples(
      List.generate(
        4,
        (i) => '{{user}}: 示例提问 $i ${'内容' * 15}\n{{char}}: 示例回答 $i ${'内容' * 15}',
      ).join('\n<START>\n'),
    );
    final history = [
      const ChatMessage(role: ChatMessageRole.user, content: '第一轮问题'),
      const ChatMessage(role: ChatMessageRole.assistant, content: '第一轮回答'),
      const ChatMessage(role: ChatMessageRole.user, content: '当前问题'),
    ];
    final unpruned = assembleBudgetedPresetRequest(
      preset: preset,
      character: card,
      history: history,
      budget: const ChatRequestBudget(
        contextTokens: null,
        replyTokens: 64,
        maxRequestBytes: null,
      ),
    );
    expect(unpruned.droppedExampleBlocks, 0);
    expect(unpruned.droppedHistoryMessages, 0);

    // Budget smaller than full examples but big enough for history without examples.
    final tight = assembleBudgetedPresetRequest(
      preset: preset,
      character: card,
      history: history,
      budget: ChatRequestBudget(
        contextTokens: unpruned.estimatedTokens - 20 + 64,
        replyTokens: 64,
        maxRequestBytes: null,
      ),
    );
    expect(tight.droppedExampleBlocks, greaterThan(0));
    expect(tight.droppedHistoryMessages, 0);
    expect(tight.messages.last.content, contains('当前问题'));
  });

  test('binary-searches oldest history drop while preserving latest user prompt', () {
    final card = storageCharacter();
    final history = [
      for (var i = 0; i < 12; i++) ...[
        ChatMessage(role: ChatMessageRole.user, content: '旧问题 $i ${'铺垫文字' * 12}'),
        ChatMessage(role: ChatMessageRole.assistant, content: '旧回答 $i ${'铺垫回应' * 12}'),
      ],
      const ChatMessage(role: ChatMessageRole.user, content: '最新核心提问'),
    ];
    final result = assembleBudgetedPresetRequest(
      preset: preset,
      character: card,
      history: history,
      budget: const ChatRequestBudget(
        contextTokens: 480,
        replyTokens: 120,
        maxRequestBytes: null,
      ),
    );
    expect(result.droppedHistoryMessages, greaterThan(0));
    expect(result.keptHistoryMessages, greaterThanOrEqualTo(1));
    expect(result.estimatedTokens, lessThanOrEqualTo(360));
    expect(result.messages.any((m) => m.content.contains('最新核心提问')), isTrue);
  });

  test('throws ChatRequestBudgetExceeded when mandatory prompt alone exceeds budget', () {
    final card = storageCharacter();
    final history = [
      ChatMessage(role: ChatMessageRole.user, content: '超长当前输入 ' * 200),
    ];
    expect(
      () => assembleBudgetedPresetRequest(
        preset: preset,
        character: card,
        history: history,
        budget: const ChatRequestBudget(
          contextTokens: 128,
          replyTokens: 64,
          maxRequestBytes: null,
        ),
      ),
      throwsA(isA<ChatRequestBudgetExceeded>()),
    );
    final preview = assembleBudgetedPresetRequest(
      preset: preset,
      character: card,
      history: history,
      budget: const ChatRequestBudget(
        contextTokens: 128,
        replyTokens: 64,
        maxRequestBytes: null,
      ),
      throwOnExceeded: false,
    );
    expect(preview.budgetExceeded, isTrue);
  });
}
