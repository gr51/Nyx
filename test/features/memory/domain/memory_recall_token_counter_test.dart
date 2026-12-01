// 验证召回预算按调用方选定的真实分词器计量，未知来源回退估算，边界不被逐段预留放宽。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/tokenization/local_bpe_tokenizer.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/domain/services/token_estimator.dart';
import 'package:nyx/features/memory/domain/models/memory_vector_chunk.dart';
import 'package:nyx/features/memory/domain/models/memory_vector_settings.dart';
import 'package:nyx/features/memory/domain/services/memory_recall_injector.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/services/chat_turn_planner.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_request_assembly.dart';

import '../support/memory_vector_fixtures.dart';

const _text = '窗外旧约定';
const _line = '- [角色] $_text';

MemoryRecallHit _hit() =>
    MemoryRecallHit(chunk: vectorChunk('old', _text), score: .9);

MemoryRecallCandidates _candidates(int maxTokens) => MemoryRecallCandidates(
  hits: [_hit()],
  settings: MemoryVectorSettings(maxTokens: maxTokens),
  depth: 1,
  role: PromptRole.system,
);

void main() {
  final tokenizer = LocalBpeTokenizer(
    'o200k_base',
    File('assets/tokenizers/o200k_base.tiktoken').readAsStringSync(),
  );
  final exactRequired =
      tokenizer.countTokens(MemoryRecallInjector.header) +
      tokenizer.countTokens(_line) +
      1;
  // 估算按 4 个 ASCII 字符一档、CJK 逐字计，必然大于同段的中英混排真实计数。
  final estimatedRequired =
      estimateTokens(MemoryRecallInjector.header) + estimateTokens(_line) + 1;

  test('real counter bounds header and line with one newline reserve', () {
    final note = _candidates(exactRequired).build(const [], counter: tokenizer);
    expect(note, isNotNull);
    expect(note!.text.split('\n').last, _line);
    expect(
      _candidates(exactRequired - 1).build(const [], counter: tokenizer),
      isNull,
    );
  });

  test(
    'unknown model keeps the established estimate and unchanged boundary',
    () {
      expect(
        _candidates(estimatedRequired)
            .build(const [], counter: const EstimatedTextTokenCounter()),
        isNotNull,
      );
      expect(
        _candidates(estimatedRequired - 1)
            .build(const [], counter: const EstimatedTextTokenCounter()),
        isNull,
      );
      expect(_candidates(exactRequired).build(const []), isNull);
    },
  );

  final plan = ChatTurnPlan.plain(const [
    ChatMessage(role: ChatMessageRole.user, content: '保留的用户历史'),
    ChatMessage(role: ChatMessageRole.user, content: '本轮问题'),
  ]);

  test(
    'assembly forwards its counter; the final request gate still applies',
    () {
      final exact = assembleBudgetedChatTurnRequest(
        session: vectorSession(),
        compiled: plan,
        recall: _candidates(exactRequired),
        defaultReplyTokens: 0,
        counter: tokenizer,
      );
      expect(
        exact.messages.any((message) => message.content.contains(_text)),
        isTrue,
      );
      expect(exact.contentTokensExact, isTrue);
      final estimated = assembleBudgetedChatTurnRequest(
        session: vectorSession(),
        compiled: plan,
        recall: _candidates(exactRequired),
        defaultReplyTokens: 0,
      );
      expect(estimated.contentTokensExact, isFalse);
      expect(
        estimated.messages.any((message) => message.content.contains(_text)),
        isFalse,
      );
    },
  );

  test(
    'an exact recall never pushes the whole request past its context budget',
    () {
      final baseline = assembleBudgetedChatTurnRequest(
        session: vectorSession(),
        compiled: plan,
        defaultReplyTokens: 0,
        counter: tokenizer,
      );
      final result = assembleBudgetedChatTurnRequest(
        session: vectorSession(),
        compiled: plan,
        recall: _candidates(exactRequired),
        sessionContextTokens: baseline.estimatedTokens,
        defaultReplyTokens: 0,
        counter: tokenizer,
      );
      expect(result.budgetExceeded, isFalse);
      expect(
        result.estimatedTokens,
        lessThanOrEqualTo(baseline.estimatedTokens),
      );
      expect(result.keptHistoryMessages, baseline.keptHistoryMessages);
      expect(
        result.messages.any((message) => message.content.contains(_text)),
        isFalse,
      );
    },
  );
}
