// 验证世界书的结构检查与关键词输入：数量、长度、取值范围、重复与逐行拆分。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_rules.dart';

Worldbook _book(List<WorldbookEntry> entries) =>
    Worldbook(id: 'book', name: '书', entries: entries);

WorldbookEntry _entry([String id = 'a']) =>
    WorldbookEntry(id: id, keys: const ['钟楼'], content: '正文');

void main() {
  test('空世界书、没有关键词或正文的词条都可以保存', () {
    expect(checkWorldbook(_book(const [])), isNull);
    expect(checkWorldbook(_book([WorldbookEntry(id: 'a')])), isNull);
    expect(
      checkWorldbook(
        _book([
          _entry().copyWith(
            name: ''.padRight(ResourceCatalogLimits.name, '名'),
            content: ''.padRight(ResourceCatalogLimits.entryContent, '文'),
            keys: [
              for (var index = 0; index < ResourceCatalogLimits.keys; index++)
                'key-$index',
            ],
            group: ''.padRight(ResourceCatalogLimits.keyLength, 'g'),
            order: WorldbookEntry.maxOrder,
            depth: WorldbookEntry.maxDepth,
            probability: 0,
            groupWeight: WorldbookEntry.maxGroupWeight,
            scanDepth: () => WorldbookEntry.maxScanDepth,
          ),
        ]),
      ),
      isNull,
    );
  });

  test('超出数量或长度算过大', () {
    final many = [
      for (var index = 0; index <= ResourceCatalogLimits.entries; index++)
        _entry('e$index'),
    ];
    expect(checkWorldbook(_book(many)), WorldbookProblem.tooLarge);
    expect(checkWorldbook(_book(many.sublist(1))), isNull);

    final tooManyKeys = [
      for (var index = 0; index <= ResourceCatalogLimits.keys; index++)
        'key-$index',
    ];
    for (final entry in [
      _entry().copyWith(
        content: ''.padRight(ResourceCatalogLimits.entryContent + 1, '文'),
      ),
      _entry().copyWith(keys: tooManyKeys),
      _entry().copyWith(secondaryKeys: tooManyKeys),
    ]) {
      expect(checkWorldbook(_book([entry])), WorldbookProblem.tooLarge);
    }

    final full = ''.padRight(ResourceCatalogLimits.entryContent, '文');
    final count =
        ResourceCatalogLimits.worldbookContent ~/
        ResourceCatalogLimits.entryContent;
    final atLimit = [
      for (var index = 0; index < count; index++)
        _entry('e$index').copyWith(content: full),
    ];
    expect(checkWorldbook(_book(atLimit)), isNull);
    expect(
      checkWorldbook(
        _book([...atLimit, _entry('over').copyWith(content: '多')]),
      ),
      WorldbookProblem.tooLarge,
    );
  });

  test('无效的身份、文字或取值不能保存', () {
    for (final entry in [
      WorldbookEntry(id: ''),
      WorldbookEntry(id: 'has space'),
      _entry().copyWith(name: ''.padRight(ResourceCatalogLimits.name + 1, '名')),
      _entry().copyWith(name: '两\n行'),
      _entry().copyWith(content: '含\u0000字符'),
      _entry().copyWith(keys: const ['钟楼', '钟楼']),
      _entry().copyWith(keys: const ['  ']),
      _entry().copyWith(keys: const ['两\n行']),
      _entry().copyWith(
        keys: [''.padRight(ResourceCatalogLimits.keyLength + 1, 'k')],
      ),
      _entry().copyWith(secondaryKeys: const ['夜', '夜']),
      _entry().copyWith(
        group: ''.padRight(ResourceCatalogLimits.keyLength + 1, 'g'),
      ),
      _entry().copyWith(group: '组\t名'),
      _entry().copyWith(order: -1),
      _entry().copyWith(order: WorldbookEntry.maxOrder + 1),
      _entry().copyWith(depth: -1),
      _entry().copyWith(depth: WorldbookEntry.maxDepth + 1),
      _entry().copyWith(probability: -1),
      _entry().copyWith(probability: 101),
      _entry().copyWith(groupWeight: 0),
      _entry().copyWith(groupWeight: WorldbookEntry.maxGroupWeight + 1),
      _entry().copyWith(scanDepth: () => -1),
      _entry().copyWith(scanDepth: () => WorldbookEntry.maxScanDepth + 1),
    ]) {
      expect(checkWorldbook(_book([entry])), WorldbookProblem.invalid);
    }
    expect(
      checkWorldbook(_book([_entry('same'), _entry('same')])),
      WorldbookProblem.invalid,
    );
  });

  test('关键词每行一个，去掉空行、首尾空白与重复', () {
    expect(worldbookKeysFromText(''), isEmpty);
    expect(worldbookKeysFromText(' 钟楼 \n\n码头\r\n钟楼\n  \nBell Tower'), [
      '钟楼',
      '码头',
      'Bell Tower',
    ]);
  });

  test('关键词过多或过长时给出原因', () {
    expect(worldbookKeysProblem(const []), isNull);
    expect(worldbookKeysProblem(const ['钟楼', '码头']), isNull);
    expect(
      worldbookKeysProblem([
        for (var index = 0; index <= ResourceCatalogLimits.keys; index++)
          'key-$index',
      ]),
      '最多 64 个关键词',
    );
    expect(
      worldbookKeysProblem([
        ''.padRight(ResourceCatalogLimits.keyLength + 1, 'k'),
      ]),
      '每个关键词最多 256 个字符，不能包含控制字符',
    );
    expect(worldbookKeysProblem(const ['制\t表']), isNotNull);
  });

  test('词条与世界书按内容比较', () {
    final entry = _entry().copyWith(secondaryKeys: const ['夜']);
    expect(entry, _entry().copyWith(secondaryKeys: const ['夜']));
    expect(
      entry.hashCode,
      _entry().copyWith(secondaryKeys: const ['夜']).hashCode,
    );
    for (final other in [
      entry.copyWith(id: 'b'),
      entry.copyWith(keys: const ['码头']),
      entry.copyWith(secondaryKeys: const []),
      entry.copyWith(logic: WorldbookKeyLogic.andAll),
      entry.copyWith(caseSensitive: () => false),
      entry.copyWith(scanDepth: () => 3),
      entry.copyWith(enabled: false),
      entry.copyWith(group: '组'),
    ]) {
      expect(other, isNot(entry));
    }
    // An optional setting can be handed back to the defaults.
    expect(
      entry.copyWith(scanDepth: () => 3).copyWith(scanDepth: () => null),
      entry,
    );

    expect(_book([entry]), _book([entry]));
    expect(_book([entry]), isNot(_book([entry, _entry('b')])));
    expect(_book([entry]), isNot(_book([entry]).copyWith(name: '另一本')));
    expect(_book([entry]), isNot(_book([entry]).withRevision(2)));
  });
}
