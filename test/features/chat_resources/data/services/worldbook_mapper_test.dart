// 验证世界书与目录 JSON 的往返、对多余或错型字段的拒绝，以及旧版词条的升级。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_rules.dart';

final _book = Worldbook(
  id: 'book',
  name: '北城',
  revision: 9,
  entries: [
    WorldbookEntry(
      id: 'tower',
      name: '钟楼',
      keys: const ['钟楼', 'Bell Tower'],
      secondaryKeys: const ['夜'],
      logic: WorldbookKeyLogic.notAny,
      content: '钟楼在北边。\n每到整点敲响。',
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
      ignoreBudget: true,
      group: '地点, 北城',
      groupOverride: true,
      groupWeight: 40,
    ),
    WorldbookEntry(id: 'plain', content: '常驻', constant: true),
  ],
);

Map<String, dynamic> _stored(Worldbook book) =>
    jsonDecode(jsonEncode(WorldbookMapper.encode(book)))
        as Map<String, dynamic>;

Map<String, dynamic> _firstEntry(Map<String, dynamic> map) =>
    (map['entries'] as List).first as Map<String, dynamic>;

void main() {
  test('a worldbook survives being stored and read back', () {
    final restored = WorldbookMapper.decode(_stored(_book));

    expect(restored, _book);
    expect(restored.entries.first.caseSensitive, isTrue);
    expect(restored.entries.first.matchWholeWords, isFalse);
    // Settings left to the defaults stay that way.
    expect(restored.entries.last.caseSensitive, isNull);
    expect(restored.entries.last.scanDepth, isNull);
    expect(checkWorldbook(restored), isNull);

    final empty = Worldbook(id: 'e', name: '空', entries: const []);
    expect(WorldbookMapper.decode(_stored(empty)), empty);
  });

  test('unknown, missing or mistyped fields are malformed', () {
    final changes = <String, void Function(Map<String, dynamic> map)>{
      'extra key': (map) => map['description'] = '',
      'missing key': (map) => map.remove('revision'),
      'name of the wrong type': (map) => map['name'] = 1,
      'entries of the wrong type': (map) => map['entries'] = {},
      'entry of the wrong type': (map) => map['entries'] = ['entry'],
      'extra entry key': (map) => _firstEntry(map)['bogus'] = 2,
      'missing entry key': (map) => _firstEntry(map).remove('groupWeight'),
      'keys of the wrong type': (map) => _firstEntry(map)['keys'] = '钟楼',
      'a key of the wrong type': (map) => _firstEntry(map)['keys'] = [1],
      'unknown logic': (map) => _firstEntry(map)['logic'] = 'xor',
      'unknown position': (map) => _firstEntry(map)['position'] = 'outlet',
      'unknown role': (map) => _firstEntry(map)['role'] = 'tool',
      'fractional order': (map) => _firstEntry(map)['order'] = 1.5,
      'text for a switch': (map) => _firstEntry(map)['constant'] = 'yes',
      'text for a choice': (map) => _firstEntry(map)['caseSensitive'] = 'no',
      'fractional scan depth': (map) => _firstEntry(map)['scanDepth'] = 2.5,
    };

    for (final MapEntry(key: reason, value: change) in changes.entries) {
      final map = _stored(_book);
      change(map);
      expect(
        () => WorldbookMapper.decode(map),
        throwsFormatException,
        reason: reason,
      );
    }
    expect(() => WorldbookMapper.decode('book'), throwsFormatException);
  });

  test('more entries or keys than may be held are refused as too large', () {
    final tooLarge = throwsA(
      isA<ResourceCatalogException>().having(
        (error) => error.issue,
        'issue',
        ResourceCatalogIssue.tooLarge,
      ),
    );
    final manyEntries = _stored(_book);
    manyEntries['entries'] = List.filled(1001, _firstEntry(manyEntries));
    expect(() => WorldbookMapper.decode(manyEntries), tooLarge);

    final manyKeys = _stored(_book);
    _firstEntry(manyKeys)['keys'] = [
      for (var index = 0; index < 65; index++) 'key-$index',
    ];
    expect(() => WorldbookMapper.decode(manyKeys), tooLarge);
  });

  test('an entry from before positions keeps its keys, text and switches', () {
    final book = WorldbookMapper.decodeLegacy({
      'id': 'old',
      'name': '旧书',
      'revision': 3,
      'entries': [
        {
          'id': 'e',
          'keys': ['钟楼', '码头'],
          'content': '钟声响了。',
          'constant': false,
          'enabled': false,
        },
        {
          'id': 'c',
          'keys': <String>[],
          'content': '常驻',
          'constant': true,
          'enabled': true,
        },
      ],
    });

    expect([book.id, book.name, book.revision], ['old', '旧书', 3]);
    expect(book.entries, [
      WorldbookEntry(
        id: 'e',
        keys: const ['钟楼', '码头'],
        content: '钟声响了。',
        enabled: false,
      ),
      WorldbookEntry(id: 'c', content: '常驻', constant: true),
    ]);
    expect(checkWorldbook(book), isNull);
    expect(WorldbookMapper.decode(_stored(book)), book);
    // Each form is only accepted where it is expected.
    expect(
      () => WorldbookMapper.decodeLegacy(_stored(_book)),
      throwsFormatException,
    );
    expect(
      () => WorldbookMapper.decode({
        'id': 'old',
        'name': '旧书',
        'revision': 3,
        'entries': [
          {
            'id': 'e',
            'keys': ['钟楼'],
            'content': '钟声响了。',
            'constant': false,
            'enabled': true,
          },
        ],
      }),
      throwsFormatException,
    );
  });

  test('v10 stores compatibility documents and v1 through v9 keep strict shapes', () {
    final original = Worldbook(
      id: 'source-book', name: '源书', revision: 1,
      source: const WorldbookSource(
        document: '{"name":"源书","entries":{"0":{"key":["k"],"content":"c"}}}',
        projectedName: '源书',
      ),
      entries: [WorldbookEntry(
        id: 'source-entry', keys: const ['k'], content: 'c',
        compatibility: WorldbookEntryCompatibility(
          document: '{"key":["k"],"content":"c","future":true}',
          sourceKey: '0',
        ),
      )],
    );
    expect(WorldbookMapper.decode(_stored(original)), original);
    for (var version = 1; version <= 9; version++) {
      final legacy = _stored(_book);
      legacy.remove('source');
      if (version < 4) {
        legacy['entries'] = [
          for (final entry in legacy['entries'] as List)
            {
              'id': (entry as Map<String, dynamic>)['id'],
              'keys': entry['keys'],
              'content': entry['content'],
              'constant': entry['constant'],
              'enabled': entry['enabled'],
            },
        ];
      } else {
        for (final entry in legacy['entries'] as List) {
          (entry as Map<String, dynamic>).remove('compatibility');
          if (version < 7) {
            entry.remove('sticky');
            entry.remove('cooldown');
            entry.remove('delay');
          }
        }
      }
      expect(WorldbookMapper.decodeVersion(legacy, version), isA<Worldbook>());
    }
    final invalidV10 = _stored(original);
    _firstEntry(invalidV10)['compatibility'] = {
      ...(_firstEntry(invalidV10)['compatibility'] as Map<String, dynamic>),
      'unknown': true,
    };
    expect(() => WorldbookMapper.decode(invalidV10), throwsFormatException);
    expect(() => WorldbookMapper.decodeV9(_stored(original)), throwsFormatException);
    expect(() => WorldbookMapper.decodeVersion(_stored(original), 11), throwsFormatException);
  });
}
