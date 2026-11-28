// 验证角色卡后台脚本清单的结构、隔离、顺序及安全边界。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/services/character_script_inventory.dart';

const _scriptsPath = r'$.extensions.tavern_helper.scripts';

Map<String, Object?> _card(Object? scripts) => {
  'extensions': {
    'tavern_helper': {'scripts': scripts},
  },
};

Map<String, Object?> _script(String id, {bool enabled = true}) => {
  'type': 'script',
  'id': id,
  'name': 'Synthetic script',
  'enabled': enabled,
  'content': '/* inert fixture */',
};

Map<String, Object?> _folder(
  String id,
  List<Object?> scripts, {
  bool enabled = true,
}) => {
  'type': 'folder',
  'id': id,
  'name': 'Synthetic folder',
  'enabled': enabled,
  'icon': 'folder',
  'color': '#009988',
  'scripts': scripts,
};

CharacterScriptInventory _extract(
  List<Object?> scripts, {
  String cardId = 'card-a',
}) => CharacterScriptInventory.extract(_card(scripts), cardId: cardId);

Matcher _fails(CharacterScriptInventoryIssue issue, {String? at}) {
  final matcher = isA<CharacterScriptInventoryException>().having(
    (error) => error.issue,
    'issue',
    issue,
  );
  return throwsA(
    at == null ? matcher : matcher.having((error) => error.path, 'path', at),
  );
}

void main() {
  test('reads only flat or tagged V2/V3 public extension paths', () {
    const cardId = 'library-id';
    final flat = _card([_script('public')]);
    final decoded = jsonDecode(jsonEncode(flat)) as Map<String, dynamic>;
    expect(
      CharacterScriptInventory.extract(
        decoded,
        cardId: cardId,
      ).scripts.single.identity,
      (cardId: cardId, externalId: 'public'),
    );

    for (final spec in ['chara_card_v2', 'chara_card_v3']) {
      final inventory = CharacterScriptInventory.extract({
        ..._card([_script('wrong-level')]),
        'spec': spec,
        'data': flat,
      }, cardId: cardId);
      expect(inventory.scripts.single.identity.externalId, 'public');
    }

    final otherExtension = <Object?>[];
    otherExtension.add(otherExtension);
    final noScripts = CharacterScriptInventory.extract({
      'tavern_helper': {'scripts': 'not the public path'},
      'extensions': {
        'tavern_helper': {'variables': otherExtension},
      },
    }, cardId: cardId);
    expect(noScripts.entries, isEmpty);
    expect(noScripts.scripts, isEmpty);
  });

  test('preserves folder order and separate declared and effective flags', () {
    final inventory = _extract([
      _script('first'),
      _folder('off', [
        _script('in-off-folder'),
        _script('also-off', enabled: false),
      ], enabled: false),
      _folder('empty', []),
      _folder('on', [
        _script('in-on-folder'),
        _script('off-in-on-folder', enabled: false),
      ]),
      _script('last'),
    ]);
    expect(inventory.entries.map((entry) => entry.identity.externalId), [
      'first',
      'off',
      'empty',
      'on',
      'last',
    ]);
    expect(inventory.scripts.map((script) => script.identity.externalId), [
      'first',
      'in-off-folder',
      'also-off',
      'in-on-folder',
      'off-in-on-folder',
      'last',
    ]);
    expect(inventory.scripts.map((script) => script.effectivelyEnabled), [
      true,
      false,
      false,
      true,
      false,
      true,
    ]);
    final off = inventory.entries[1] as CharacterScriptFolder;
    expect(off.declaredEnabled, isFalse);
    expect(off.metadata['icon'], 'folder');
    expect(off.scripts.first.declaredEnabled, isTrue);
    expect(off.scripts.first.folderIdentity, off.identity);
    expect(off.scripts.first, same(inventory.scripts[1]));
    expect(inventory.scripts.first.folderIdentity, isNull);
    expect((inventory.entries[2] as CharacterScriptFolder).scripts, isEmpty);
  });

  test('keeps source, code, dependencies and buttons as inert metadata', () {
    const content = '  /* exact imported text */\r\n';
    final inventory = _extract([
      {
        ..._script('metadata'),
        'content': content,
        'info': 'Author notes',
        'source': {'uri': 'https://example.invalid/script.js'},
        'code': 'opaque alternate code field',
        'dependencies': [
          'https://example.invalid/dependency.js',
          {'module': 'inert-metadata'},
        ],
        'button': {
          'enabled': false,
          'buttons': [
            {'name': 'First', 'visible': true, 'variant': 'other'},
            {'name': 'Second', 'visible': false},
          ],
        },
        'data': {'value': 7, 'optional': null},
        'export_with': {'data': false, 'button': true, 'future': true},
      },
    ]);
    final script = inventory.scripts.single;
    expect(script.content, content);
    expect(script.source, {'uri': 'https://example.invalid/script.js'});
    expect(script.code, 'opaque alternate code field');
    expect(script.dependencies, [
      'https://example.invalid/dependency.js',
      {'module': 'inert-metadata'},
    ]);
    expect(script.metadata['info'], 'Author notes');
    expect(script.metadata['data'], {'value': 7, 'optional': null});
    expect(script.metadata['export_with'], {
      'data': false,
      'button': true,
      'future': true,
    });
    final buttons = script.buttonSettings!;
    expect(buttons.enabled, isFalse);
    expect(buttons.buttons.map((button) => (button.name, button.visible)), [
      ('First', true),
      ('Second', false),
    ]);
    final rawSettings = script.metadata['button'] as Map<String, Object?>;
    final rawButtons = rawSettings['buttons'] as List<Object?>;
    expect(rawButtons.first, {
      'name': 'First',
      'visible': true,
      'variant': 'other',
    });
  });

  test('uses card-scoped IDs stable across rename and folder moves', () {
    final flat = _extract([_script('s')]).scripts.single;
    final moved = _extract([
      _folder('new-folder', [
        {..._script('s'), 'name': 'Renamed'},
      ]),
    ]).scripts.single;
    final otherCard = _extract([_script('s')], cardId: 'card-b').scripts.single;
    expect(moved.identity, flat.identity);
    expect(otherCard.identity, isNot(flat.identity));
    expect(otherCard.identity.externalId, flat.identity.externalId);
  });

  test('rejects duplicate IDs even within disabled entries', () {
    expect(
      () => _extract([
        _script('duplicate'),
        _folder('off', [_script('duplicate')], enabled: false),
      ]),
      _fails(
        CharacterScriptInventoryIssue.duplicateId,
        at: '$_scriptsPath[1].scripts[0].id',
      ),
    );
    expect(
      () => _extract([
        _folder('duplicate', [_script('duplicate')]),
      ]),
      _fails(
        CharacterScriptInventoryIssue.duplicateId,
        at: '$_scriptsPath[0].scripts[0].id',
      ),
    );
  });

  test('snapshots the data without modifying or retaining mutable input', () {
    final values = <Object?>[
      <String, Object?>{'note': 'original'},
    ];
    final script = {..._script('s'), 'future': values};
    final children = <Object?>[script];
    final card = _card([_folder('f', children)]);
    final before = jsonEncode(card);
    final inventory = CharacterScriptInventory.extract(card, cardId: 'card-a');
    expect(jsonEncode(card), before);

    (values.first as Map<String, Object?>)['note'] = 'changed';
    values.add(42);
    script['content'] = 'changed';
    children.clear();
    expect(inventory.scripts.single.content, '/* inert fixture */');
    final copy = inventory.scripts.single.metadata['future'] as List<Object?>;
    expect(copy, [
      {'note': 'original'},
    ]);
    expect(() => inventory.entries.clear(), throwsUnsupportedError);
    expect(() => inventory.scripts.clear(), throwsUnsupportedError);
    final folder = inventory.entries.single as CharacterScriptFolder;
    expect(() => folder.scripts.clear(), throwsUnsupportedError);
    expect(() => folder.metadata.clear(), throwsUnsupportedError);
    expect(() => copy.clear(), throwsUnsupportedError);
    expect(
      () => (copy.first as Map<String, Object?>).clear(),
      throwsUnsupportedError,
    );
  });

  test(
    'rejects present malformed data without returning a partial inventory',
    () {
      expect(
        () => CharacterScriptInventory.extract(_card(null), cardId: 'a'),
        _fails(CharacterScriptInventoryIssue.malformed, at: _scriptsPath),
      );
      expect(
        () => _extract([
          _script('valid'),
          {..._script('bad'), 'enabled': 'true'},
        ]),
        _fails(
          CharacterScriptInventoryIssue.malformed,
          at: '$_scriptsPath[1].enabled',
        ),
      );
      expect(
        () => _extract([_script(' ')]),
        _fails(
          CharacterScriptInventoryIssue.malformed,
          at: '$_scriptsPath[0].id',
        ),
      );
      expect(
        () => _extract([
          {..._script('bad'), 'content': 42},
        ]),
        _fails(
          CharacterScriptInventoryIssue.malformed,
          at: '$_scriptsPath[0].content',
        ),
      );
      expect(
        () => _extract([
          {
            ..._script('bad'),
            'button': {
              'enabled': true,
              'buttons': [
                {'name': 'First', 'visible': 1},
              ],
            },
          },
        ]),
        _fails(
          CharacterScriptInventoryIssue.malformed,
          at: '$_scriptsPath[0].button.buttons[0].visible',
        ),
      );
      expect(
        () => _extract([
          _folder('parent', [_folder('unsupported', [])]),
        ]),
        _fails(
          CharacterScriptInventoryIssue.unsupportedShape,
          at: '$_scriptsPath[0].scripts[0].type',
        ),
      );
    },
  );

  test('rejects unsafe keys, cycles, and non-JSON values in extras', () {
    final cyclic = <Object?>[];
    cyclic.add(cyclic);
    for (final value in <Object?>[
      {'__proto__': {}},
      {
        'constructor': {'prototype': {}},
      },
      {1: 'not a string key'},
      cyclic,
      double.infinity,
      DateTime.utc(2026),
      String.fromCharCode(0xd800),
    ]) {
      expect(
        () => _extract([
          {..._script('s'), 'future': value},
        ]),
        _fails(CharacterScriptInventoryIssue.unsafeMetadata),
      );
    }
  });

  test('bounds UTF-8 text per value and across the entire script tree', () {
    const max = CharacterScriptInventory.maxStringBytes;
    final atLimit = '🧪' * ((max - 4) ~/ 4) + '界x';
    final inventory = _extract([
      {..._script('s'), 'content': atLimit},
    ]);
    expect(inventory.scripts.single.content, atLimit);
    expect(
      () => _extract([
        {..._script('s'), 'content': '${atLimit}x'},
      ]),
      _fails(CharacterScriptInventoryIssue.limitExceeded),
    );
    // The code alone fits the aggregate budget; keys and other strings count.
    expect(
      () => _extract([
        for (
          var i = 0;
          i < CharacterScriptInventory.maxTotalTextBytes ~/ max;
          i++
        )
          {..._script('s$i'), 'content': atLimit},
      ]),
      _fails(CharacterScriptInventoryIssue.limitExceeded),
    );
  });

  test('bounds depth and node counts including unknown metadata', () {
    Object? deep(int levels) {
      Object? value = 'leaf';
      for (var i = 0; i < levels; i++) {
        value = [value];
      }
      return value;
    }

    const max = CharacterScriptInventory.maxDepth;
    expect(
      _extract([
        {..._script('s'), 'future': deep(max - 2)},
      ]).scripts,
      hasLength(1),
    );
    expect(
      () => _extract([
        {..._script('s'), 'future': deep(max - 1)},
      ]),
      _fails(CharacterScriptInventoryIssue.limitExceeded),
    );

    final row = List<Object?>.filled(
      CharacterScriptInventory.maxCollectionEntries,
      null,
    );
    expect(
      () => _extract([
        {
          ..._script('s'),
          'future': [...row, null],
        },
      ]),
      _fails(CharacterScriptInventoryIssue.limitExceeded),
    );
    expect(
      () => _extract([
        {
          ..._script('s'),
          'future': List.filled(
            CharacterScriptInventory.maxNodes ~/ row.length + 1,
            row,
          ),
        },
      ]),
      _fails(CharacterScriptInventoryIssue.limitExceeded),
    );
  });

  test(
    'bounds total entries and buttons including those declared disabled',
    () {
      expect(
        () => _extract([
          _folder('f', [
            for (var i = 0; i < CharacterScriptInventory.maxEntries; i++)
              _script('s$i'),
          ], enabled: false),
        ]),
        _fails(CharacterScriptInventoryIssue.limitExceeded),
      );
      expect(
        () => _extract([
          {
            ..._script('s', enabled: false),
            'button': {
              'enabled': false,
              'buttons': List.filled(
                CharacterScriptInventory.maxButtonsPerScript + 1,
                {'name': 'Button', 'visible': false},
              ),
            },
          },
        ]),
        _fails(
          CharacterScriptInventoryIssue.limitExceeded,
          at: '$_scriptsPath[0].button.buttons',
        ),
      );
    },
  );
}
