// 验证世界书文件的导入：SillyTavern 世界书与角色卡 lorebook 两种写法、位置与取值的换算，及各类不可用文件。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_rules.dart';

Worldbook _import(Object? json, {String name = '文件名'}) {
  var next = 0;
  return importStWorldbook(
    utf8.encode(jsonEncode(json)),
    name: name,
    newId: () => 'new-${++next}',
  );
}

/// A world file holding [entries], numbered as SillyTavern does.
Map<String, dynamic> _world(List<Map<String, dynamic>> entries) => {
  'entries': {
    for (final (index, entry) in entries.indexed)
      '$index': {'uid': index, ...entry},
  },
};

WorldbookEntry _one(Map<String, dynamic> entry) =>
    _import(_world([entry])).entries.single;

Matcher _fails(ResourceImportIssue issue) => throwsA(
  isA<ResourceImportException>().having((error) => error.issue, 'issue', issue),
);

void main() {
  group('SillyTavern 世界书', () {
    test('词条的各项设置按原样读入', () {
      final book = _import(
        _world([
          {
            'key': ['钟楼', ' Bell Tower '],
            'keysecondary': ['夜'],
            'comment': '钟楼',
            'content': '钟楼在北边。',
            'constant': false,
            'selective': true,
            'selectiveLogic': 2,
            'order': 250,
            'position': 4,
            'disable': true,
            'probability': 60,
            'useProbability': true,
            'depth': 2,
            'role': 2,
            'group': '地点',
            'groupOverride': true,
            'groupWeight': 40,
            'scanDepth': 6,
            'caseSensitive': true,
            'matchWholeWords': false,
            'excludeRecursion': true,
            'preventRecursion': true,
            'delayUntilRecursion': true,
            'ignoreBudget': true,
            // Not acted on by this app.
            'sticky': 3,
            'vectorized': true,
          },
          {'key': <String>[], 'content': '常驻', 'constant': true},
        ]),
      );

      expect(book.id, 'new-1');
      expect(book.name, '文件名');
      expect(book.revision, 0);
      expect(
        book.entries
            .map(
              (entry) => entry.copyWith(
                compatibility: const WorldbookEntryCompatibility.none(),
              ),
            )
            .toList(),
        [
          WorldbookEntry(
            id: 'new-2',
            name: '钟楼',
            keys: const ['钟楼', 'Bell Tower'],
            secondaryKeys: const ['夜'],
            logic: WorldbookKeyLogic.notAny,
            content: '钟楼在北边。',
            enabled: false,
            order: 250,
            position: WorldbookPosition.atDepth,
            depth: 2,
            role: PromptRole.assistant,
            probability: 60,
            caseSensitive: true,
            matchWholeWords: false,
            scanDepth: 6,
            excludeRecursion: true,
            preventRecursion: true,
            delayUntilRecursion: true,
            sticky: 3,
            ignoreBudget: true,
            group: '地点',
            groupOverride: true,
            groupWeight: 40,
          ),
          WorldbookEntry(id: 'new-3', content: '常驻', constant: true),
        ],
      );
      expect(checkWorldbook(book), isNull);
    });

    test('位置编号换成对应的位置', () {
      for (final (number, position) in [
        (0, WorldbookPosition.beforeCharacter),
        (1, WorldbookPosition.afterCharacter),
        (4, WorldbookPosition.atDepth),
        (5, WorldbookPosition.examplesTop),
        (6, WorldbookPosition.examplesBottom),
      ]) {
        final entry = _one({
          'key': ['k'],
          'content': 'c',
          'position': number,
        });
        expect(entry.position, position, reason: '$number');
        expect(entry.enabled, isTrue);
        expect(entry.depth, WorldbookEntry.defaultDepth);
      }
      expect(
        _one({
          'key': ['k'],
          'content': 'c',
        }).position,
        WorldbookPosition.beforeCharacter,
      );
    });

    test('保留 2、3、7 位置和未知位置字段并无损导出', () {
      for (final number in [2, 3, 7, 42]) {
        final raw = {
          'key': ['k'],
          'content': 'c',
          'position': number,
          'unknownExtension': {'safe': true},
        };
        final imported = _import(_world([raw]));
        final exported = exportStWorldbookDocument(imported);
        final entries = (exported['entries'] as Map<String, dynamic>);
        expect(entries['0'], {'uid': 0, ...raw}, reason: 'position $number');
      }
    });

    test('未知命名位置和错型位置标记为不支持并保留原文', () {
      for (final position in [
        'future_custom_position',
        true,
        ['future'],
        {'future': true},
      ]) {
        final raw = {
          'key': ['k'],
          'content': 'c',
          'position': position,
        };
        final imported = _import(_world([raw]));
        final entry = imported.entries.single;
        expect(entry.compatibility.position, WorldbookExternalPosition.unknown);
        expect(entry.runtimeSupported, isFalse);
        expect(
          exportStWorldbookDocument(imported)['entries'],
          _world([raw])['entries'],
        );
      }
      for (final position in [null, 'before_char', 'after_char']) {
        final raw = {
          'key': ['k'],
          'content': 'c',
          'position': ?position,
        };
        final entry = _one(raw);
        expect(entry.compatibility.position, isNull);
        expect(entry.runtimeSupported, isTrue);
      }
      final nullPosition = _one({
        'key': ['k'],
        'content': 'c',
        'position': null,
      });
      expect(nullPosition.compatibility.position, isNull);
      expect(nullPosition.runtimeSupported, isTrue);
      final extensionPosition = _one({
        'key': ['k'],
        'content': 'c',
        'position': 'future_custom_position',
        'extensions': {'position': 4},
      });
      expect(extensionPosition.position, WorldbookPosition.atDepth);
      expect(extensionPosition.compatibility.position, isNull);
      expect(extensionPosition.runtimeSupported, isTrue);
    });

    test('保留递归数值档位、概率开关、match 字段与自动化标识', () {
      final original = {
        'key': ['入口'],
        'content': '门开了',
        'delayUntilRecursion': 2.5,
        'probability': 35,
        'useProbability': false,
        'matchCharacterDescription': true,
        'matchScenario': true,
        'automationId': 'safe-id',
        'vectorized': true,
        'useGroupScoring': true,
        'custom': ['preserved'],
      };
      final book = _import(_world([original]));
      final entry = book.entries.single;
      expect(entry.compatibility.recursionDelayLevel, 2.5);
      expect(entry.compatibility.useProbability, isFalse);
      expect(entry.compatibility.matchSources, {
        WorldbookMatchSource.characterDescription,
        WorldbookMatchSource.scenario,
      });
      expect(entry.compatibility.automationId, 'safe-id');
      expect(entry.runtimeSupported, isFalse);
      expect(
        exportStWorldbookDocument(book)['entries'],
        _world([original])['entries'],
      );
    });

    test('编辑投影字段时保留同一原始词条的未知字段', () {
      final imported = _import(
        _world([
          {
            'key': ['k'],
            'content': 'old',
            'custom': {
              'deep': [1, 2],
            },
          },
        ]),
      );
      final book = imported.copyWith(
        entries: [imported.entries.single.copyWith(content: 'new')],
      );
      final exported = exportStWorldbookDocument(book);
      final entry = ((exported['entries'] as Map)['0'] as Map);
      expect(entry['content'], 'new');
      expect(entry['custom'], {
        'deep': [1, 2],
      });
    });

    test('编辑卡片词条后保留扩展字段并写回位置扩展', () {
      final imported = _import({
        'data': {
          'character_book': {
            'name': '卡片',
            'extensions': {'bookFuture': 9},
            'entries': [
              {
                'keys': ['k'],
                'content': 'old',
                'position': 'after_char',
                'extensions': {
                  'position': 1,
                  'future': {'keep': true},
                },
              },
            ],
          },
        },
      });
      final changed = imported.copyWith(
        entries: [
          imported.entries.single.copyWith(
            content: 'new',
            position: WorldbookPosition.atDepth,
            depth: 7,
          ),
        ],
      );
      final root = exportStWorldbookDocument(changed);
      final card = root;
      final entry = (card['entries'] as List).single as Map;
      expect(card['extensions'], {'bookFuture': 9});
      expect(entry['content'], 'new');
      expect(entry['position'], 'after_char');
      expect(entry['extensions'], {
        'position': 4,
        'future': {'keep': true},
        'depth': 7,
      });
    });

    test('卡片编辑按导入优先级回写且不归一化冲突字段', () {
      final originalEntry = {
        'keys': ['old-key'],
        'enabled': true,
        'content': 'old',
        'position': 'after_char',
        'comment': '顶层名',
        'name': '别名名',
        'order': 3,
        'insertion_order': 6,
        'depth': 4,
        'role': 0,
        'extensions': {
          'depth': 9,
          'role': 2,
          'unknown': null,
          'future': {'keep': true},
        },
      };
      final imported = _import({
        'wrapperFuture': null,
        'data': {
          'character_book': {
            'name': '卡片',
            'extensions': {'bookFuture': null},
            'entries': [originalEntry],
          },
        },
      });
      final edited = imported.copyWith(
        entries: [
          imported.entries.single.copyWith(
            keys: const ['new-key'],
            name: '编辑名',
            order: 12,
            depth: 7,
            role: PromptRole.user,
            position: WorldbookPosition.atDepth,
          ),
        ],
      );

      final root = exportStWorldbookDocument(edited);
      final card = root;
      final exportedEntry = (card['entries'] as List).single as Map;
      expect(card['extensions'], {'bookFuture': null});
      expect(exportedEntry, {
        ...originalEntry,
        'keys': ['new-key'],
        'comment': '编辑名',
        'order': 12,
        'depth': 7,
        'role': 1,
        'extensions': {
          'depth': 9,
          'role': 2,
          'unknown': null,
          'future': {'keep': true},
          'position': 4,
        },
      });
      final reimported = _import(root).entries.single;
      expect(reimported.keys, ['new-key']);
      expect(reimported.name, '编辑名');
      expect(reimported.order, 12);
      expect(reimported.depth, 7);
      expect(reimported.role, PromptRole.user);
      expect(reimported.position, WorldbookPosition.atDepth);
    });

    test('顶层字段别名冲突时只改有效表示且扩展值编辑原处更新', () {
      final raw = {
        'key': ['top-key'],
        'keys': ['alias-key'],
        'comment': 'top-name',
        'name': 'alias-name',
        'order': 4,
        'insertion_order': 8,
        'position': 4,
        'depth': 4,
        'role': 0,
        'extensions': {'position': 6, 'depth': 9, 'role': 2, 'unknown': null},
      };
      final imported = _import(_world([raw]));
      final edited = imported.copyWith(
        entries: [
          imported.entries.single.copyWith(
            keys: const ['edited-key'],
            name: 'edited-name',
            order: 12,
            position: WorldbookPosition.examplesTop,
            depth: 7,
            role: PromptRole.user,
          ),
        ],
      );
      final exported = exportStWorldbookDocument(edited);
      final output = ((exported['entries'] as Map)['0'] as Map);
      expect(output, {
        'uid': 0,
        ...raw,
        'key': ['edited-key'],
        'comment': 'edited-name',
        'order': 12,
        'position': 5,
        'depth': 7,
        'role': 1,
      });
      final reimported = _import(exported).entries.single;
      expect(reimported.keys, ['edited-key']);
      expect(reimported.name, 'edited-name');
      expect(reimported.order, 12);
      expect(reimported.position, WorldbookPosition.examplesTop);
      expect(reimported.depth, 7);
      expect(reimported.role, PromptRole.user);
    });

    test('作者注释位置改为插入对话，等待宏引用或位置不认识的词条导入后停用', () {
      for (final number in [2, 3]) {
        final entry = _one({
          'key': ['k'],
          'content': 'c',
          'position': number,
          'depth': 9,
        });
        expect(entry.position, WorldbookPosition.beforeCharacter);
        expect(entry.depth, 9);
        expect(entry.enabled, isTrue);
        expect(
          entry.compatibility.position,
          number == 2
              ? WorldbookExternalPosition.beforeAuthorNote
              : WorldbookExternalPosition.afterAuthorNote,
        );
        expect(entry.runtimeSupported, isTrue);
      }
      for (final number in [7, 99, -1]) {
        final unsent = _one({
          'key': ['k'],
          'content': 'c',
          'position': number,
        });
        expect(unsent.enabled, isTrue, reason: '$number');
        expect(unsent.position, WorldbookPosition.beforeCharacter);
        expect(unsent.runtimeSupported, isFalse, reason: '$number');
      }
      // A numeric token that overflows to infinity is rejected before source retention.
      expect(
        () => importStWorldbook(
          utf8.encode(
            '{"entries":{"0":{"key":["k"],"content":"c","position":1e9999,'
            '"order":1e9999,"depth":-1e9999}}}',
          ),
          name: 'x',
        ),
        _fails(ResourceImportIssue.unrecognized),
      );
    });

    test('未启用的附加条件与概率不生效', () {
      final entry = _one({
        'key': ['k'],
        'keysecondary': ['夜'],
        'selective': false,
        'content': 'c',
        'probability': 30,
        'useProbability': false,
      });
      expect(entry.secondaryKeys, isEmpty);
      expect(entry.probability, 30);
      expect(entry.compatibility.useProbability, isFalse);
      // An entry that does not say it is selective is not.
      expect(
        _one({
          'key': ['k'],
          'keysecondary': ['夜'],
          'content': 'c',
        }).secondaryKeys,
        isEmpty,
      );
      expect(
        _one({
          'key': ['k'],
          'content': 'c',
          'probability': 30,
        }).probability,
        30,
      );
    });

    test('越界的数值收进范围，缺失或错型的字段取默认值', () {
      final clamped = _one({
        'key': ['k'],
        'content': 'c',
        'order': 1e9,
        'position': 4,
        'depth': -3,
        'probability': 250,
        'groupWeight': 0,
        'scanDepth': 5000,
        'role': 1,
      });
      expect(clamped.order, WorldbookEntry.maxOrder);
      expect(clamped.depth, 0);
      expect(clamped.probability, 100);
      expect(clamped.groupWeight, 1);
      expect(clamped.scanDepth, WorldbookEntry.maxScanDepth);
      expect(clamped.role, PromptRole.user);

      final loose = _one({
        'key': 'a, b,,a',
        'content': 7,
        'comment': ['x'],
        'order': '10',
        'caseSensitive': 'yes',
        'scanDepth': null,
        'group': 3,
        'delayUntilRecursion': 2,
        'constant': 1,
      });
      expect(loose.keys, ['a', 'b']);
      expect(loose.content, '');
      expect(loose.name, '');
      expect(loose.order, WorldbookEntry.defaultOrder);
      expect(loose.caseSensitive, isNull);
      expect(loose.scanDepth, isNull);
      expect(loose.group, '');
      expect(loose.delayUntilRecursion, isTrue);
      expect(loose.constant, isFalse);
    });

    test('关键词与名称整理成单行，过长的关键词不要，过长的名称截短', () {
      final entry = _one({
        'key': [
          '两\n行',
          ''.padRight(257, 'k'),
          ''.padRight(256, 'j'),
          for (var index = 0; index < 80; index++) 'key-$index',
          1,
          '  ',
        ],
        'comment': '名\t称${''.padRight(200, '长')}',
        'content': '含\u0000字符',
      });
      expect(entry.keys.length, ResourceCatalogLimits.keys);
      expect(entry.keys.first, '两 行');
      expect(entry.keys[1], ''.padRight(ResourceCatalogLimits.keyLength, 'j'));
      expect(entry.keys[2], 'key-0');
      expect(entry.name.length, ResourceCatalogLimits.name);
      expect(entry.name, startsWith('名 称'));
      expect(entry.content, '含字符');
      expect(
        checkWorldbook(
          _import(
            _world([
              {
                'key': ['k'],
                'content': 'c',
              },
            ]),
          ),
        ),
        isNull,
      );
    });

    test('文件自带的名称优先于文件名，都没有时用占位名', () {
      expect(_import({..._world([]), 'name': ' 北城 '}).name, '北城');
      expect(_import(_world([]), name: '').name, '导入的世界书');
      expect(_import({..._world([]), 'name': 3}, name: '我的书').name, '我的书');
    });

    test('指定身份时世界书用它，词条仍各取新的身份', () {
      final book = importStWorldbook(
        utf8.encode(
          jsonEncode(
            _world([
              {
                'key': ['k'],
                'content': 'c',
              },
            ]),
          ),
        ),
        name: '书',
        id: 'lore-card',
        newId: () => 'fresh',
      );
      expect(book.id, 'lore-card');
      expect(book.entries.single.id, 'fresh');
    });

    test('词条按文件中的顺序排列，不是对象的项跳过', () {
      final book = _import({
        'entries': {
          '7': {
            'key': ['a'],
            'content': '甲',
          },
          '2': 'broken',
          '3': {
            'key': ['b'],
            'content': '乙',
          },
        },
      });
      expect(book.entries.map((entry) => entry.content), ['甲', '乙']);
      expect(book.entries.map((entry) => entry.id), ['new-2', 'new-3']);
    });
  });

  group('角色卡 lorebook', () {
    final entry = {
      'keys': ['钟楼'],
      'secondary_keys': ['夜'],
      'content': '钟楼在北边。',
      'name': '钟楼',
      'enabled': false,
      'insertion_order': 30,
      'constant': true,
      'selective': true,
      'position': 'after_char',
      'extensions': {
        'position': 4,
        'depth': 1,
        'role': 1,
        'probability': 50,
        'useProbability': true,
        'selectiveLogic': 3,
        'group': '地点',
        'group_override': true,
        'group_weight': 20,
        'scan_depth': 3,
        'case_sensitive': false,
        'match_whole_words': true,
        'exclude_recursion': true,
        'prevent_recursion': true,
        'delay_until_recursion': true,
        'ignore_budget': true,
      },
    };
    final expected = WorldbookEntry(
      id: 'new-2',
      name: '钟楼',
      keys: const ['钟楼'],
      secondaryKeys: const ['夜'],
      logic: WorldbookKeyLogic.andAll,
      content: '钟楼在北边。',
      constant: true,
      enabled: false,
      order: 30,
      position: WorldbookPosition.atDepth,
      depth: 1,
      role: PromptRole.user,
      probability: 50,
      caseSensitive: false,
      matchWholeWords: true,
      scanDepth: 3,
      excludeRecursion: true,
      preventRecursion: true,
      delayUntilRecursion: true,
      ignoreBudget: true,
      group: '地点',
      groupOverride: true,
      groupWeight: 20,
    );

    test('单独的 lorebook、lorebook_v3 文件与角色卡内嵌的都能读', () {
      final book = {
        'name': '北城',
        'entries': [entry],
      };
      for (final json in [
        book,
        {'spec': 'lorebook_v3', 'data': book},
        {
          'spec': 'chara_card_v2',
          'data': {'name': '青禾', 'character_book': book},
        },
      ]) {
        final imported = _import(json);
        expect(imported.name, '北城');
        expect(
          imported.entries.single.copyWith(
            compatibility: const WorldbookEntryCompatibility.none(),
          ),
          expected,
        );
      }
    });

    test('角色卡只保存内嵌世界书，独立世界书与 lorebook_v3 保留原封装', () {
      final book = {
        'name': '北城',
        'extensions': {'future': true},
        'entries': [entry],
      };
      final standalone = book;
      final lorebook = {'spec': 'lorebook_v3', 'data': book};
      final card = {
        'spec': 'chara_card_v3',
        'data': {'name': '青禾', 'character_book': book},
        'tavern_helper': {'largeScript': ''.padRight(10000, 'x')},
      };
      final rootCard = {
        'character_book': book,
        'alternate_greetings': ['hello'],
      };

      final standaloneImport = _import(standalone);
      final lorebookImport = _import(lorebook);
      final cardImport = _import(card);
      final rootCardImport = _import(rootCard);

      expect(standaloneImport.source!.document, jsonEncode(standalone));
      expect(lorebookImport.source!.document, jsonEncode(lorebook));
      expect(cardImport.source!.document, jsonEncode(book));
      expect(rootCardImport.source!.document, jsonEncode(book));
      expect(exportStWorldbookDocument(cardImport), book);
      expect(exportStWorldbookDocument(rootCardImport), book);
      expect(exportStWorldbookDocument(lorebookImport), lorebook);
    });

    test('没有扩展字段时只分角色设定前后两处', () {
      WorldbookEntry plain(Object? position) => _import({
        'entries': [
          {
            'keys': ['k'],
            'content': 'c',
            'position': ?position,
          },
        ],
      }).entries.single;

      expect(plain('before_char').position, WorldbookPosition.beforeCharacter);
      expect(plain('after_char').position, WorldbookPosition.afterCharacter);
      expect(plain(null).position, WorldbookPosition.afterCharacter);
      expect(plain(null).order, WorldbookEntry.defaultOrder);
    });

    test('没写启用的词条停用，没标附加条件的词条不带附加关键词', () {
      WorldbookEntry card(Map<String, dynamic> fields) => _import({
        'entries': [
          {
            'keys': ['k'],
            'secondary_keys': ['夜'],
            'content': 'c',
            ...fields,
          },
        ],
      }).entries.single;

      expect(card({}).enabled, isFalse);
      expect(card({'enabled': 1}).enabled, isFalse);
      expect(card({'enabled': true}).enabled, isTrue);
      expect(card({}).secondaryKeys, isEmpty);
      expect(card({'selective': false}).secondaryKeys, isEmpty);
      expect(card({'selective': true}).secondaryKeys, ['夜']);
      // A world file leaves `disable` out only by accident, and stays on.
      expect(
        _one({
          'key': ['k'],
          'content': 'c',
        }).enabled,
        isTrue,
      );
    });
  });

  test('不是文本或不是世界书的文件说明原因', () {
    for (final bytes in [
      utf8.encode('{"entries": {'),
      const [0xff, 0xfe, 0x00],
      const <int>[],
    ]) {
      expect(
        () => importStWorldbook(bytes, name: 'x'),
        _fails(ResourceImportIssue.unreadable),
      );
    }
    for (final json in [
      const [],
      'book',
      const {'name': '没有词条'},
      const {'entries': 'none'},
      // A preset is JSON too, and so is a card without a lorebook.
      const {'prompts': []},
      const {
        'spec': 'chara_card_v2',
        'data': {'name': '青禾'},
      },
      const {
        'data': {'character_book': 'none'},
      },
    ]) {
      expect(() => _import(json), _fails(ResourceImportIssue.unrecognized));
    }
  });

  test('拒绝重复 JSON 键与超过节点边界的文档', () {
    expect(
      () => importStWorldbook(
        utf8.encode('{"entries":{"0":{"key":["a"],"key":["b"]}}}'),
        name: '重复键',
      ),
      _fails(ResourceImportIssue.unreadable),
    );
    expect(
      () => importStWorldbook(
        utf8.encode(
          '{"entries":{"0":{"key":["k"],"content":"c"},'
          '"extension":${jsonEncode(List.filled(110000, null))}}}',
        ),
        name: '超大结构',
      ),
      _fails(ResourceImportIssue.tooLarge),
    );
  });

  test('词条过多或正文过长的文件算过大', () {
    final entry = {
      'key': ['k'],
      'content': 'c',
    };
    expect(
      () => _import(
        _world(List.filled(ResourceCatalogLimits.entries + 1, entry)),
      ),
      _fails(ResourceImportIssue.tooLarge),
    );
    expect(
      _import(_world(List.filled(ResourceCatalogLimits.entries, entry)))
          .entries
          .length,
      ResourceCatalogLimits.entries,
    );
    expect(
      () => _import(
        _world([
          {
            'key': ['k'],
            'content': ''.padRight(ResourceCatalogLimits.entryContent + 1, '文'),
          },
        ]),
      ),
      _fails(ResourceImportIssue.tooLarge),
    );
    final full = {
      'key': ['k'],
      'content': ''.padRight(ResourceCatalogLimits.entryContent, 'x'),
    };
    final fullCount =
        ResourceCatalogLimits.worldbookContent ~/
        ResourceCatalogLimits.entryContent;
    final entries = List.filled(fullCount, full);
    expect(
      _import(_world(entries)).entries
          .fold<int>(0, (sum, entry) => sum + entry.content.length),
      ResourceCatalogLimits.worldbookContent,
    );
    expect(
      () => _import(_world([...entries, entry])),
      _fails(ResourceImportIssue.tooLarge),
    );
  });
}
