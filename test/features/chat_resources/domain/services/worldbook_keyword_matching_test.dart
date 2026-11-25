// 验证异步有界正则关键词与同步激活共用时序、预算和递归内核。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_activation.dart';

import '../../../../support/inline_regex_matcher.dart';

void main() {
  Worldbook book(List<WorldbookEntry> entries) =>
      Worldbook(id: 'book', name: '世界书', revision: 1, entries: entries);
  WorldbookEntry entry(String key, {String id = 'entry'}) =>
      WorldbookEntry(id: id, keys: [key], content: id);

  test('正则标志控制匹配，转义斜杠与附加键可用', () async {
    final result = await evaluateWorldbooksAsync(
      books: [
        book([
          entry('/cat/i').copyWith(
            caseSensitive: () => true,
            matchWholeWords: () => true,
            secondaryKeys: [r'/north\/gate/i'],
          ),
        ]),
      ],
      messages: ['CONCATENATE NORTH/GATE'],
      regexMatcher: InlineRegexMatcher(),
    );
    expect(result.lore.before, ['entry']);
  });

  test('无效表达式回退字面，未知与重复标志不误解析', () async {
    for (final key in ['/(/', '/cat/ii', '/cat/z', '/north/gate/']) {
      final result = await evaluateWorldbooksAsync(
        books: [
          book([entry(key)]),
        ],
        messages: [key],
        regexMatcher: InlineRegexMatcher(),
      );
      expect(result.lore.before, ['entry'], reason: key);
    }
  });

  test('缺匹配器及超时不能变成否定副键的命中', () async {
    final blocked = book([
      entry('tower')
          .copyWith(secondaryKeys: ['/cat/'], logic: WorldbookKeyLogic.notAny),
    ]);
    await expectLater(
      evaluateWorldbooksAsync(books: [blocked], messages: ['tower']),
      throwsA(isA<RegexFailure>()),
    );
    final matcher = InlineRegexMatcher()..failure = RegexFailureKind.timeout;
    await expectLater(
      evaluateWorldbooksAsync(
        books: [blocked],
        messages: ['tower'],
        regexMatcher: matcher,
      ),
      throwsA(isA<RegexFailure>()),
    );
  });

  test('正则命中生成计时，同轮sticky不重复概率；同步字面仍兼容', () async {
    final value = book([
      entry('/tower/i').copyWith(sticky: () => 3, cooldown: () => 2),
    ]);
    final first = await evaluateWorldbooksAsync(
      books: [value],
      messages: ['TOWER'],
      messageCount: 2,
      regexMatcher: InlineRegexMatcher(),
    );
    final next = await evaluateWorldbooksAsync(
      books: [value],
      messages: ['none'],
      messageCount: 4,
      timing: first.timing,
      regexMatcher: InlineRegexMatcher(),
    );
    expect(next.lore.before, ['entry']);
    expect(first.timing.effects.single.stickyUntil, 5);
    final plain = book([entry('tower')]);
    expect(
      (await evaluateWorldbooksAsync(
        books: [plain],
        messages: ['tower'],
      )).lore.before,
      activateWorldbooks(books: [plain], messages: ['tower']).before,
    );
  });

  test('有递归时保持原始总32轮界限', () async {
    final value = book([
      for (var index = 0; index < 33; index++)
        WorldbookEntry(
          id: 'entry-$index',
          keys: ['node-$index!'],
          content: 'node-${index + 1}!',
        ),
    ]);
    final synchronous = evaluateWorldbooks(
      books: [value],
      messages: ['node-0!'],
    );
    final asynchronous = await evaluateWorldbooksAsync(
      books: [value],
      messages: ['node-0!'],
    );
    expect(synchronous.lore.before, hasLength(32));
    expect(asynchronous.lore.before, synchronous.lore.before);
  });
}
