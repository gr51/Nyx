// 回归世界书计时边界、重试快照与目录旧版正则字段的组合迁移。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_activation.dart';
import 'package:nyx/features/stories/data/services/chat_worldbook_timing_mapper.dart';

void main() {
  Worldbook book({int revision = 1}) => Worldbook(
    id: 'book', name: '世界书', revision: revision,
    entries: [WorldbookEntry(
      id: 'entry', keys: const ['塔'], content: '钟楼', sticky: 2, cooldown: 3,
    )],
  );

  test('粘滞结束后冷却从精确边界开始，跳过扫描不延长', () {
    final first = evaluateWorldbooks(books: [book()], messages: ['塔'], messageCount: 1);
    expect(first.lore.before, ['钟楼']);
    final sticky = evaluateWorldbooks(books: [book()], messages: ['无关键词'], messageCount: 2, timing: first.timing);
    expect(sticky.lore.before, ['钟楼']);
    final cooling = evaluateWorldbooks(books: [book()], messages: ['塔'], messageCount: 4, timing: first.timing);
    expect(cooling.lore.before, isEmpty);
    expect(cooling.timing.effects.single.cooldownUntil, 6);
    final expired = evaluateWorldbooks(books: [book()], messages: ['塔'], messageCount: 6, timing: cooling.timing);
    expect(expired.lore.before, ['钟楼']);
    expect(first.timing.effects.single.cooldownUntil, 0);
  });

  test('修订改变失效旧计时，重试使用检查点之前的快照', () {
    final first = evaluateWorldbooks(books: [book()], messages: ['塔'], messageCount: 1);
    final changed = evaluateWorldbooks(books: [book(revision: 2)], messages: ['无关键词'], messageCount: 2, timing: first.timing);
    expect(changed.lore.before, isEmpty);
    const before = WorldbookTimingState.empty();
    final checkpoint = WorldbookTimingCheckpoint(turnId: 'turn-one', before: before, after: first.timing);
    expect(identical(checkpoint.forTurn('turn-one'), before), isTrue);
    expect(identical(checkpoint.forTurn(null), first.timing), isTrue);
  });

  test('计时持久化允许粘滞加冷却的总上界而拒绝过长冷却', () {
    final checkpoint = WorldbookTimingCheckpoint(
      turnId: 'turn-one', before: const WorldbookTimingState.empty(),
      after: WorldbookTimingState([const WorldbookTimedEffect(
        bookId: 'book', entryId: 'entry', revision: 1, activatedAt: 2050,
        stickyUntil: 12050, cooldownUntil: 22050,
      )]),
    );
    final restored = ChatWorldbookTimingMapper.decode(ChatWorldbookTimingMapper.encode(checkpoint), 'turn-one');
    expect(restored!.after.effects.single.cooldownUntil, 22050);
  });

  test('目录 v10 保留 v6 literalReplacement，不复用时序分支的 v6', () {
    final original = ResourceCatalogSnapshot(
      revision: 1, worldbooks: [book()],
      regexRules: [RegexRule(
        id: 'regex', name: '旧规则', revision: 1,
        pattern: '/tower/g', replacement: r'$1', literalReplacement: true,
      )],
    );
    final encoded = ResourceCatalogMapper.encode(original);
    final document = jsonDecode(utf8.decode(encoded)) as Map<String, dynamic>;
    expect(document['version'], ResourceCatalogMapper.version);
    final regex = (document['regexRules'] as List).single as Map;
    regex
      ..remove('scriptPlacements')
      ..remove('scriptType')
      ..remove('scriptSource');
    final entries = ((document['worldbooks'] as List).single as Map)['entries'] as List;
    (entries.single as Map).remove('sticky');
    (entries.single as Map).remove('cooldown');
    (entries.single as Map).remove('delay');
    (entries.single as Map).remove('compatibility');
    ((document['worldbooks'] as List).single as Map).remove('source');
    document['version'] = 6;
    final restored = ResourceCatalogMapper.decode(utf8.encode(jsonEncode(document)));
    expect(restored.worldbooks.single.entries.single.sticky, isNull);
    expect(restored.regexRules.single.literalReplacement, isTrue);
    expect(restored.regexRules.single.replacement, r'$1');
  });
}
