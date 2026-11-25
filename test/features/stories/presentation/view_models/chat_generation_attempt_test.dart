// 验证单次生成的推理累积上限、字符边界和会话状态隔离。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_generation_attempt.dart';

ChatGenerationAttempt _attempt() => ChatGenerationAttempt(
  session: ChatSession(
    const CharacterCard(
      id: 'a',
      name: 'A',
      description: '',
      tags: [],
      openingMessage: '',
    ),
    id: 'session', now: DateTime.utc(2026),
  ),
  text: 'question',
  retryId: null,
);

void main() {
  test('reasoning changes no session state and empty input is inert', () {
    final attempt = _attempt();
    final revision = attempt.session.revision;
    expect(attempt.reasoning, isEmpty);
    expect(attempt.appendReasoning(''), isFalse);
    expect(attempt.appendReasoning('思考'), isTrue);
    expect(attempt.appendReasoning('继续'), isTrue);
    expect(attempt.reasoning, '思考继续');
    expect(attempt.session.revision, revision);
    expect(attempt.session.turns, isEmpty);
  });

  test('exact cap and overflowing deltas discard all later reasoning', () {
    for (final extra in [0, 10]) {
      final attempt = _attempt();
      final text = List.filled(ChatGenerationAttempt.maxReasoningCodeUnits + extra, 'x').join();
      expect(attempt.appendReasoning(text), isTrue);
      expect(attempt.reasoning.length, ChatGenerationAttempt.maxReasoningCodeUnits);
      expect(attempt.appendReasoning('later'), isFalse);
      expect(attempt.reasoning.length, ChatGenerationAttempt.maxReasoningCodeUnits);
    }
  });

  test('overflow retains the available prefix without splitting a surrogate pair', () {
    final attempt = _attempt();
    final prefix = List.filled(ChatGenerationAttempt.maxReasoningCodeUnits - 3, 'x').join();
    attempt.appendReasoning(prefix);
    expect(attempt.appendReasoning('a😀tail'), isTrue);
    expect(attempt.reasoning, '${prefix}a😀');
    expect(attempt.appendReasoning('later'), isFalse);

    final boundary = _attempt();
    final nearLimit = List.filled(ChatGenerationAttempt.maxReasoningCodeUnits - 1, 'x').join();
    boundary.appendReasoning(nearLimit);
    expect(boundary.appendReasoning('😀tail'), isFalse);
    expect(boundary.reasoning, nearLimit);
    expect(boundary.appendReasoning('a'), isFalse);

    final splitPair = _attempt();
    splitPair.appendReasoning(nearLimit);
    expect(splitPair.appendReasoning('\uD83D'), isFalse);
    expect(splitPair.appendReasoning('\uDE00'), isFalse);
    expect(splitPair.reasoning, nearLimit);
  });
}
