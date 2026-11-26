// 覆盖目标轮隔离、按标识替换与移除、一次性消费和拒绝批次的原子性。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_request.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/services/chat_generation_prompt_planner.dart';
import 'package:nyx/features/stories/domain/services/chat_prompt_injection_registry.dart';

void main() {
  const one = ChatPromptInjection(id: 'one', role: ChatMessageRole.system, content: 'once', once: true);
  const kept = ChatPromptInjection(id: 'kept', role: ChatMessageRole.user, content: 'kept');

  test('once is consumed only for its target; persistent survives retry', () {
    final registry = ChatPromptInjectionRegistry();
    registry.inject('turn-a', [one, kept]);
    registry.inject('turn-b', [one]);
    registry.consume('turn-a', registry.snapshot('turn-a'));
    expect(registry.snapshot('turn-a'), [kept]);
    expect(registry.snapshot('turn-b'), [one]);
    expect(registry.uninject('turn-a', 'kept'), isTrue);
    expect(registry.uninject('turn-a', 'kept'), isFalse);
  });

  test('snapshot does not consume a later replacement of the same id', () {
    final registry = ChatPromptInjectionRegistry();
    registry.inject('turn', [one]);
    final snapshot = registry.snapshot('turn');
    const replacement = ChatPromptInjection(id: 'one', role: ChatMessageRole.user, content: 'new', once: true);
    registry.inject('turn', [replacement]);
    registry.consume('turn', snapshot);
    expect(registry.snapshot('turn'), [replacement]);
    registry.clearTarget('turn');
    expect(registry.snapshot('turn'), isEmpty);
  });

  test('invalid batch leaves the previous snapshot untouched', () {
    final registry = ChatPromptInjectionRegistry();
    registry.inject('turn', [one]);
    expect(() => registry.inject('turn', [kept,
      const ChatPromptInjection(id: 'bad', role: ChatMessageRole.user, content: 'x', depth: -1),
    ]), throwsA(isA<ChatFailure>()));
    expect(registry.snapshot('turn'), [one]);
  });

  test('aggregate retained bytes and target count are bounded atomically', () {
    final registry = ChatPromptInjectionRegistry();
    final content = List.filled(ChatGenerationPromptPlanner.maxPromptBytes, 'a').join();
    final large = ChatPromptInjection(id: 'large', role: ChatMessageRole.user, content: content);
    registry.inject('first', [large]);
    registry.inject('second', [large]);
    expect(() => registry.inject('third', [one]), throwsA(isA<ChatFailure>().having(
      (failure) => failure.kind, 'kind', ChatFailureKind.requestTooLarge,
    )));
    expect(registry.snapshot('third'), isEmpty);
    expect(registry.snapshot('first'), [large]);
    registry.clear();
    for (var i = 0; i < ChatPromptInjectionRegistry.maxTargets; i++) {
      registry.inject('turn-$i', [one]);
    }
    expect(() => registry.inject('extra', [one]), throwsA(isA<ChatFailure>()));
    registry.clearTarget('turn-0');
    registry.inject('extra', [one]);
    expect(registry.snapshot('extra'), [one]);
  });
}
