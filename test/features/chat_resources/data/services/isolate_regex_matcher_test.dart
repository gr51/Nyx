// 验证后台 isolate 的正则匹配：结果与就地匹配一致、请求依次进行、无效表达式报错，失控的表达式到时中止且不拖累后续请求。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/isolate_regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_pattern.dart';

Matcher _fails(RegexFailureKind kind) => throwsA(
  isA<RegexFailure>().having((failure) => failure.kind, 'kind', kind),
);

void main() {
  late IsolateRegexMatcher matcher;
  setUp(() => matcher = IsolateRegexMatcher());
  tearDown(() => matcher.close());

  test('finds what the expression matches, groups and all', () async {
    final found = await matcher.find(
      RegexPattern.parse(r'/(?<key>\w+)=(\d+)?/g'),
      ['a=1, b=', '', 'none'],
    );

    expect(found, hasLength(3));
    final [first, second] = found[0];
    expect([first.start, first.end], [0, 3]);
    expect(first.groups, ['a=1', 'a', '1']);
    expect(first.named, {'key': 'a'});
    // A group that took no part is null, not empty.
    expect(second.groups, ['b=', 'b', null]);
    expect(second.named, {'key': 'b'});
    expect(found[1], isEmpty);
    expect(found[2], isEmpty);
  });

  test('a pattern that is not global stops at the first match', () async {
    final found = await matcher.find(RegexPattern.parse('/A/i'), ['aaa']);
    expect(found.single.single.end, 1);
  });

  test('requests are answered in the order they were made', () async {
    final answers = await Future.wait([
      for (final letter in ['a', 'b', 'c'])
        matcher.find(RegexPattern.parse('/$letter/g'), ['abcabc']),
    ]);
    expect(
      [for (final answer in answers) answer.single.map((hit) => hit.start)],
      [
        [0, 3],
        [1, 4],
        [2, 5],
      ],
    );
  });

  test('an expression that does not compile is told apart', () async {
    await expectLater(
      matcher.find(const RegexPattern(source: '('), ['text']),
      _fails(RegexFailureKind.invalid),
    );
    // The worker lives on.
    expect(
      (await matcher.find(RegexPattern.parse('/t/g'), ['text'])).single,
      hasLength(2),
    );
  });

  test(
    'a runaway expression is cut off and the next request still served',
    () async {
      matcher.close();
      matcher = IsolateRegexMatcher(timeout: const Duration(milliseconds: 300));
      final watch = Stopwatch()..start();
      await expectLater(
        matcher.find(RegexPattern.parse(r'/^(a+)+$/'), [
          '${''.padRight(40, 'a')}!',
        ]),
        _fails(RegexFailureKind.timeout),
      );
      // Cut off from outside: left alone it would run for hours.
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));

      final found = await matcher.find(RegexPattern.parse('/a/g'), ['banana']);
      expect(found.single, hasLength(3));
    },
  );

  test('once closed nothing is matched', () async {
    matcher.close();
    await expectLater(
      matcher.find(RegexPattern.parse('/a/'), ['a']),
      _fails(RegexFailureKind.timeout),
    );
  });
}
