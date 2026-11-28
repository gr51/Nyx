// 覆盖大型世界书在隔离试算中的真实规模、来源校验和结果。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/isolate_worldbook_trial_runner.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_activation.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_rules.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_trial.dart';

void main() {
  test('542 条目和未使用的大型来源仍在试算时限内', () async {
    final book = _largeBook();
    // This is synthetic data, not an imported card. Prove it exercises a
    // supported size instead of hiding a bookTooLarge error behind timing.
    expect(checkWorldbook(book), isNull);
    expect(book.entries.length, 542);
    final sourceBytes = utf8.encode(book.source!.document).length;
    final entryBytes = book.entries
        .map((entry) => utf8.encode(entry.compatibility.document!).length)
        .toList();
    expect(sourceBytes, lessThanOrEqualTo(ResourceCatalogLimits.worldbookSource));
    expect(entryBytes, everyElement(lessThanOrEqualTo(ResourceCatalogLimits.worldbookSource)));
    expect(sourceBytes + entryBytes.fold(0, (a, b) => a + b),
        inInclusiveRange(10 * 1024 * 1024, ResourceCatalogLimits.worldbookSources));
    expect(book.entries.fold(0, (n, entry) => n + entry.content.length),
        inInclusiveRange(2 * 1024 * 1024, ResourceCatalogLimits.worldbookContent));
    final runner = IsolateWorldbookTrialRunner();
    addTearDown(runner.close);

    final stopwatch = Stopwatch()..start();
    final result = await runner.run(book, 'SEKAI');
    stopwatch.stop();
    // Keep the production two-second timeout as the measured contract.
    // ignore: avoid_print
    print('542-entry trial elapsed: ${stopwatch.elapsedMilliseconds} ms');
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
    expect(result.entries.map((entry) => entry.id), ['entry-0']);
    expect(result.lore.before, ['找到 SEKAI']);
    expect(result.entries.single, book.entries.first);
    expect(result.entries.single.compatibility.document,
        book.entries.first.compatibility.document);
    expect(result.usedCharacters, '找到 SEKAI'.length + 1);
    expect(book.source!.document.length, 4 * 1024 * 1024);
  });

  test('候选身份保留重复资源去重、同序顺序、分组、递归、预算及计时', () async {
    final book = Worldbook(id: 'book', name: '世界书', revision: 7, entries: [
      WorldbookEntry(id: 'a', keys: const ['SEKAI'], content: 'follow',
          group: 'one', groupOverride: true, sticky: 2, cooldown: 3),
      WorldbookEntry(id: 'b', keys: const ['SEKAI'], content: 'loser', group: 'one'),
      WorldbookEntry(id: 'c', keys: const ['follow'], content: 'second'),
      WorldbookEntry(id: 'd', keys: const ['SEKAI'], content: 'third'),
      WorldbookEntry(id: 'e', keys: const ['SEKAI'], content: 'ignored', enabled: false),
      WorldbookEntry(id: 'f', keys: const ['SEKAI'], content: 'unsupported',
          compatibility: const WorldbookEntryCompatibility.unsupported(vectorized: true)),
    ]);
    // Distinct but equal books must still deduplicate by book/entry ID.
    final duplicate = book.copyWith(entries: [for (final entry in book.entries) entry.copyWith()]);
    final activated = <String>[];
    final evaluation = evaluateWorldbooks(books: [book, duplicate], messages: ['SEKAI'],
        onActivated: (entry, _) => activated.add(entry.id));
    expect(activated, ['a', 'd', 'c']);
    expect(evaluation.lore.before, ['follow', 'second', 'third']);
    final effect = evaluation.timing.effects.single;
    expect((effect.bookId, effect.entryId, effect.revision, effect.activatedAt,
        effect.stickyUntil, effect.cooldownUntil), ('book', 'a', 7, 1, 3, 0));

    final runner = IsolateWorldbookTrialRunner();
    addTearDown(runner.close);
    final first = await runner.run(book, 'SEKAI');
    final second = await runner.run(book, 'SEKAI');
    expect(first.entries.map((entry) => entry.id), activated);
    expect(second.lore.before, evaluation.lore.before);

    final budgeted = evaluateWorldbooks(books: [book, duplicate], messages: ['SEKAI'],
        settings: const WorldbookScanSettings(budget: 7, tokenEstimator: worldbookCharacterBudgetCost));
    expect(budgeted.lore.before, ['follow']);
    final sticky = evaluateWorldbooks(books: [book], messages: ['other', 'other'],
        timing: WorldbookTimingState(evaluation.timing.effects));
    expect(sticky.lore.before, ['follow', 'second']);
  });

  test('空白和过长样本、无效条目及来源大小错误仍经 worker 返回', () async {
    final runner = IsolateWorldbookTrialRunner();
    addTearDown(runner.close);
    final empty = Worldbook(id: 'book', name: '书', entries: []);
    await expectLater(runner.run(empty, '  '), _fails(WorldbookTrialFailureKind.emptySample));
    await expectLater(runner.run(empty, _sizedText(ResourceCatalogLimits.sample + 1)),
        _fails(WorldbookTrialFailureKind.sampleTooLarge));
    await expectLater(runner.run(empty.copyWith(entries: [WorldbookEntry(id: 'bad id')]), 'SEKAI'),
        _fails(WorldbookTrialFailureKind.invalidBook));
    // Multibyte source is below the UTF-16 length cap but above the UTF-8 cap.
    final tooLarge = Worldbook(id: 'book', name: '书', entries: [],
        source: WorldbookSource(document: '中' * (ResourceCatalogLimits.worldbookSource ~/ 3 + 1), projectedName: '书'));
    await expectLater(runner.run(tooLarge, 'SEKAI'), _fails(WorldbookTrialFailureKind.bookTooLarge));
    final aggregate = Worldbook(id: 'book', name: '书',
        source: WorldbookSource(document: _sizedText(ResourceCatalogLimits.worldbookSource), projectedName: '书'),
        entries: [
          WorldbookEntry(id: 'a', compatibility: WorldbookEntryCompatibility(document: _sizedText(ResourceCatalogLimits.worldbookSource))),
          WorldbookEntry(id: 'b', compatibility: WorldbookEntryCompatibility(document: 'x')),
        ]);
    await expectLater(runner.run(aggregate, 'SEKAI'), _fails(WorldbookTrialFailureKind.bookTooLarge));
    // Failure releases the job: a later valid run can complete.
    expect((await runner.run(empty, 'SEKAI')).entries, isEmpty);
  });

  test('立即取消、替换和关闭不能返回旧任务结果', () async {
    final book = _largeBook();
    final runner = IsolateWorldbookTrialRunner();
    addTearDown(runner.close);
    final cancelled = expectLater(runner.run(book, 'SEKAI'), _fails(WorldbookTrialFailureKind.cancelled));
    runner.cancel();
    await cancelled;

    final replaced = expectLater(runner.run(book, 'SEKAI'), _fails(WorldbookTrialFailureKind.cancelled));
    final current = runner.run(book, 'no matching key');
    await replaced;
    expect((await current).entries, isEmpty);

    final closed = expectLater(runner.run(book, 'SEKAI'), _fails(WorldbookTrialFailureKind.cancelled));
    runner.close();
    await closed;
    await expectLater(runner.run(book, 'SEKAI'), _fails(WorldbookTrialFailureKind.unavailable));
  });

  test('显式短时限返回 timeout 且任务被释放', () async {
    final runner = IsolateWorldbookTrialRunner(timeout: Duration.zero);
    addTearDown(runner.close);
    await expectLater(runner.run(_largeBook(), 'SEKAI'), _fails(WorldbookTrialFailureKind.timeout));
    runner.cancel();
    runner.close();
    await expectLater(runner.run(Worldbook(id: 'empty', name: '书', entries: []), 'SEKAI'),
        _fails(WorldbookTrialFailureKind.unavailable));
  });
}

Matcher _fails(WorldbookTrialFailureKind kind) => throwsA(
    isA<WorldbookTrialFailure>().having((error) => error.kind, 'kind', kind));

Worldbook _largeBook() {
  final sourcePayload = _sizedText(4 * 1024 * 1024);
  final entryPayload = _sizedText(12 * 1024);
  final contentPayload = '说明' * 2040;
  return Worldbook(
    id: 'synthetic', name: '合成大型世界书',
    source: WorldbookSource(document: sourcePayload, projectedName: 'synthetic'),
    entries: [for (var index = 0; index < 542; index++) WorldbookEntry(
      id: 'entry-$index', keys: [index == 0 ? 'SEKAI' : 'unused-key-$index'],
      content: index == 0 ? '找到 SEKAI' : '词条内容 $index $contentPayload',
      compatibility: WorldbookEntryCompatibility(document: '$index$entryPayload', sourceKey: '$index'),
    )],
  );
}

String _sizedText(int length) {
  const chunk =
      'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx';
  final buffer = StringBuffer();
  while (buffer.length + chunk.length <= length) {
    buffer.write(chunk);
  }
  final remainder = length - buffer.length;
  if (remainder > 0) buffer.write(chunk.substring(0, remainder));
  return buffer.toString();
}
