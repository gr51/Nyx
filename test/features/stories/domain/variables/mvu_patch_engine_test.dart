// 验证 MVU 安全解析、不可变应用、Swipe 身份和非法路径隔离。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/variables/mvu_patch_engine.dart';

void main() {
  const engine = MvuPatchEngine();
  test('parses and strips instruction blocks with identity', () {
    const text =
        'hello<UpdateVariable>_.set(\'x\', 2); _.add(\'x\', 3)</UpdateVariable>!';
    final batch = engine.parse(text, turnId: 'turn-a', swipeIndex: 1);
    expect(batch.patches, hasLength(2));
    expect((batch.turnId, batch.swipeIndex), ('turn-a', 1));
    expect(MvuPatchEngine.stripMvuBlocks(text), 'hello!');
  });
  test(
    'applies without mutating base and keeps each swipe batch independent',
    () {
      final base = <String, Object?>{'score': 2};
      final first = engine.parse(
        "<UpdateVariable>_.add('score', 3)</UpdateVariable>",
        turnId: 't',
        swipeIndex: 0,
      );
      final second = engine.parse(
        "<UpdateVariable>_.set('score', 9)</UpdateVariable>",
        turnId: 't',
        swipeIndex: 1,
      );
      expect(applyMvuPatch(base, first).variables['score'], 5);
      expect(applyMvuPatch(base, second).variables['score'], 9);
      expect(base['score'], 2);
      final timeline = MvuVariableTimeline.empty()
          .put(
            MvuVariableSnapshot(
              turnId: first.turnId,
              swipeIndex: first.swipeIndex,
              variables: applyMvuPatch(base, first).variables,
            ),
          )
          .put(
            MvuVariableSnapshot(
              turnId: second.turnId,
              swipeIndex: second.swipeIndex,
              variables: applyMvuPatch(base, second).variables,
            ),
          );
      expect(timeline.forSelection('t', 0)!.variables['score'], 5);
      expect(timeline.forSelection('t', 1)!.variables['score'], 9);
    },
  );
  test('skips prototype paths and malformed values with diagnostics', () {
    final batch = engine.parse(
      "<UpdateVariable>_.set('__proto__.polluted', true); _.set('ok', {bad});</UpdateVariable>",
      turnId: 't',
      swipeIndex: 0,
    );
    final result = applyMvuPatch(const {}, batch);
    expect(result.variables, isEmpty);
    expect(result.diagnostics, isNotEmpty);
  });
}
