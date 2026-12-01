// 验证 MVU 安全解析、不可变应用、Swipe 身份和非法路径隔离。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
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
      final turn = ChatTurn.withReplies(
        id: 't',
        userText: 'hi',
        replies: [
          ChatReply(
            text: "<UpdateVariable>_.add('score', 3)</UpdateVariable>",
            status: ChatTurnStatus.complete,
          ),
          ChatReply(
            text: "<UpdateVariable>_.set('score', 9)</UpdateVariable>",
            status: ChatTurnStatus.complete,
          ),
        ],
        selectedReply: 0,
      );
      final timeline = MvuVariableTimeline.replay(
        baseVariables: base,
        turns: [turn],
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

  group('MVU 二元组与 initvar', () {
    Map<String, Object?> apply(Map<String, Object?> base, String block) =>
        applyMvuPatch(
          base,
          engine.parse(
            '<UpdateVariable>$block</UpdateVariable>',
            turnId: 't',
            swipeIndex: 0,
          ),
        ).variables;

    test('set 与 add 只改二元组第 0 项并保留说明', () {
      final base = <String, Object?>{
        '好感度': [10, '0-100'],
        '地点': ['酒馆', '当前所在地'],
      };
      final next = apply(base, "_.add('好感度', 5); _.set('地点', '森林')");
      expect(next['好感度'], [15, '0-100']);
      expect(next['地点'], ['森林', '当前所在地']);
      expect(base['好感度'], [10, '0-100']);
    });

    test('新值是数组时整体替换二元组', () {
      final next = apply(
        {'地点': ['酒馆', '说明']},
        "_.set('地点', ['a', 'b', 'c'])",
      );
      expect(next['地点'], ['a', 'b', 'c']);
    });

    test('嵌套路径的二元组同样保留说明', () {
      final next = apply({
        '角色': {
          '生命': [3, '0-5'],
        },
      }, "_.add('角色.生命', -1)");
      expect((next['角色']! as Map)['生命'], [2, '0-5']);
    });

    test('JSON 正文剥除各层 \$meta，非 JSON 返回 null', () {
      final parsed = MvuInitvar.parseJsonBody(
        '{"\$meta": {"v": 1}, "a": {"\$meta": 2, "b": [1, "说明"]}}',
      );
      expect(parsed, {
        'a': {
          'b': [1, '说明'],
        },
      });
      expect(MvuInitvar.parseJsonBody('a: 1'), isNull);
      expect(MvuInitvar.parseJsonBody('{"a": 1,'), isNull);
    });

    test('替换 {{user}} 与 <char> 宏，键名不变', () {
      final out = MvuInitvar.substituteMacros(
        {
          '<user>': ['<user>与{{ char }}', '说明'],
        },
        userName: '旅人',
        charName: '莉莉',
      );
      expect(out, {
        '<user>': ['旅人与莉莉', '说明'],
      });
    });

    test('识别按行误拆的损坏树并以 initvar 原文重建', () {
      const broken = <String, Object?>{'"角色"': '{', '"好感度"': '[10, "说明"],'};
      expect(MvuInitvar.isLineSplitJson(broken), isTrue);
      expect(MvuInitvar.isLineSplitJson({'角色': '{'}), isFalse);
      final seeded = MvuInitvar.seed(
        broken,
        initvarBody: '{"角色": {"名字": ["<char>", "说明"]}}',
        userName: 'u',
        charName: '莉莉',
      );
      expect(seeded, {
        '角色': {
          '名字': ['莉莉', '说明'],
        },
      });
    });

    test('健康的现有树不被 initvar 覆盖', () {
      const existing = <String, Object?>{'好感度': 40};
      expect(
        MvuInitvar.seed(
          existing,
          initvarBody: '{"好感度": 0}',
          userName: 'u',
          charName: 'c',
        ),
        same(existing),
      );
    });
  });
}
