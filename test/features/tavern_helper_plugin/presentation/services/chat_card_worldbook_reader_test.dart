// 验证角色卡脚本只能同步发现当前会话世界书，并按现代契约异步读取词条。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/services/chat_card_worldbook_reader.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_protocol.dart';

import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  test(
    'discovers only selected books and gives duplicate names unique keys',
    () async {
      final repository = MemoryResourceCatalogRepository(
        ResourceCatalogSnapshot(
          worldbooks: [
            _book('hidden', 'Private'),
            _book('two', 'Shared'),
            _book('one', 'Shared'),
            _book('literal', 'Shared [one]'),
            _book('hiddenLiteral', 'Shared [two]'),
          ],
        ),
      );
      final reader = await ChatCardWorldbookReader.load(
        repository: repository,
        selection: ChatResourceSelection(
          characterWorldbookId: 'one',
          worldbookIds: ['literal', 'two', 'one'],
        ),
        isCurrent: _current,
        requestCurrent: _current,
      );

      expect(reader.getWorldbookNames(), [
        'Shared [one]',
        'Shared [two]',
        'Shared [one] #2',
      ]);
      expect(reader.getCharWorldbookNames('current'), {
        'primary': 'Shared [one] #2',
        'additional': <String>[],
      });
      for (final (name, id) in [
        ('Shared [one]', 'literal'),
        ('Shared [two]', 'two'),
        ('Shared [one] #2', 'one'),
      ]) {
        final entries = await reader.getWorldbook(
          name,
          requestCurrent: _current,
        );
        expect(entries.single['content'], id);
      }
      for (final name in ['Shared', 'Private', 'hidden', 'hiddenLiteral']) {
        await expectLater(
          reader.getWorldbook(name, requestCurrent: _current),
          _failure(TavernError.unavailable),
        );
      }
      expect(
        () => reader.getChatWorldbookName('current'),
        _failure(TavernError.unavailable),
      );
      expect(
        () => reader.getCharWorldbookNames('other'),
        _failure(TavernError.unavailable),
      );
      expect(repository.loads, 1);
      expect(repository.saves, 0);
    },
  );

  test('distinguishes single, absent and deleted bindings', () async {
    final catalog = ResourceCatalogSnapshot(
      worldbooks: [
        Worldbook(id: 'selected', name: 'Empty but available', entries: []),
      ],
    );
    final reader = await _load(
      catalog,
      ChatResourceSelection(
        characterWorldbookId: 'deletedCard',
        worldbookIds: ['selected'],
      ),
    );
    expect(reader.getCharWorldbookNames('current'), {
      'primary': null,
      'additional': <String>[],
    });
    expect(reader.getChatWorldbookName('current'), 'Empty but available');
    expect(
      await reader.getWorldbook(
        'Empty but available',
        requestCurrent: _current,
      ),
      isEmpty,
    );
    expect(
      () => reader.getChatWorldbookName('other'),
      _failure(TavernError.unavailable),
    );

    final absent = await _load(catalog, const ChatResourceSelection.empty());
    expect(absent.getWorldbookNames(), isEmpty);
    expect(absent.getChatWorldbookName('current'), isNull);

    final deleted = await _load(
      catalog,
      ChatResourceSelection(worldbookIds: ['deleted']),
    );
    expect(deleted.getWorldbookNames(), isEmpty);
    expect(
      () => deleted.getChatWorldbookName('current'),
      _failure(TavernError.unavailable),
    );
    await expectLater(
      deleted.getWorldbook('Empty but available', requestCurrent: _current),
      _failure(TavernError.unavailable),
    );
  });

  test('maps an imported entry to the public modern shape', () async {
    final imported = projectStWorldbookEntry(
      {
        'uid': 42,
        'comment': 'Imported',
        'disable': true,
        'key': ['river', '/lake/i'],
        'selective': true,
        'keysecondary': ['bridge'],
        'selectiveLogic': 2,
        'content': 'Entry text',
        'position': 4,
        'role': 1,
        'depth': 3,
        'order': 50,
        'scanDepth': 5,
        'useProbability': false,
        'probability': 10,
        'excludeRecursion': true,
        'delayUntilRecursion': 2,
        'sticky': 4,
        'cooldown': 6,
      },
      'imported',
      sourceKey: '7',
    );
    final fromObjectKey = WorldbookEntry(
      id: 'keyed',
      compatibility: WorldbookEntryCompatibility(sourceKey: '0'),
    );
    final reader = await _single([
      WorldbookEntry(id: 'native', constant: true, role: PromptRole.assistant),
      imported,
      fromObjectKey,
    ]);
    final entries = await reader.getWorldbook(
      'Selected',
      requestCurrent: _current,
    );
    expect(entries.map((entry) => entry['uid']), [1, 42, 0]);
    expect(entries[1], {
      'uid': 42,
      'name': 'Imported',
      'enabled': false,
      'strategy': {
        'type': 'selective',
        'keys': ['river', '/lake/i'],
        'keys_secondary': {
          'logic': 'not_any',
          'keys': ['bridge'],
        },
        'scan_depth': 5,
      },
      'position': {'type': 'at_depth', 'role': 'user', 'depth': 3, 'order': 50},
      'content': 'Entry text',
      'probability': 100,
      'recursion': {
        'prevent_incoming': true,
        'prevent_outgoing': false,
        'delay_until': 2,
      },
      'effect': {'sticky': 4, 'cooldown': 6, 'delay': null},
    });
    expect(entries.first['strategy'], {
      'type': 'constant',
      'keys': <String>[],
      'keys_secondary': {'logic': 'and_any', 'keys': <String>[]},
      'scan_depth': 'same_as_global',
    });
  });

  test(
    'reads outlet position without exposing unsupported or raw fields',
    () async {
      final outlet = WorldbookEntry(
        id: 'outlet',
        position: WorldbookPosition.afterCharacter,
        caseSensitive: true,
        ignoreBudget: true,
        group: 'group',
        compatibility: WorldbookEntryCompatibility(
          document: '{"uid":9,"extra":{"opaque":"source"},"budget":12}',
          position: WorldbookExternalPosition.outlet,
          outletName: 'channel',
          vectorized: true,
          automationId: 'external',
        ),
      );
      final reader = await _single([outlet]);
      final entry = (await reader.getWorldbook(
        'Selected',
        requestCurrent: _current,
      )).single;
      expect(entry['position'], {
        'type': 'outlet',
        'role': 'system',
        'depth': WorldbookEntry.defaultDepth,
        'order': WorldbookEntry.defaultOrder,
      });
      expect((entry['strategy'] as Map)['type'], 'vectorized');
      expect(entry['enabled'], isTrue);
      expect(
        entry.keys,
        unorderedEquals([
          'uid',
          'name',
          'enabled',
          'strategy',
          'position',
          'content',
          'probability',
          'recursion',
          'effect',
        ]),
      );
      expect(
        () => (entry['position'] as Map)['type'] = 'other',
        throwsUnsupportedError,
      );
    },
  );

  test('rejects unknown positions and conflicting imported UIDs', () async {
    final unknown = await _single([
      WorldbookEntry(
        id: 'unknown',
        compatibility: WorldbookEntryCompatibility(
          position: WorldbookExternalPosition.unknown,
        ),
      ),
    ]);
    await expectLater(
      unknown.getWorldbook('Selected', requestCurrent: _current),
      _failure(TavernError.unavailable),
    );

    final duplicate = await _single([
      for (final id in ['first', 'second'])
        WorldbookEntry(
          id: id,
          compatibility: WorldbookEntryCompatibility(sourceKey: '42'),
        ),
    ]);
    await expectLater(
      duplicate.getWorldbook('Selected', requestCurrent: _current),
      _failure(TavernError.unavailable),
    );
  });

  test(
    'rejects an expired catalog load and permanently revokes a stale reader',
    () async {
      final catalog = ResourceCatalogSnapshot(
        worldbooks: [_book('one', 'One')],
      );
      final repository = MemoryResourceCatalogRepository(catalog);
      final gate = Completer<ResourceCatalogSnapshot>();
      repository.loadBarrier = gate.future;
      var current = true;
      final selection = ChatResourceSelection(worldbookIds: ['one']);
      Future<ChatCardWorldbookReader> load() => ChatCardWorldbookReader.load(
        repository: repository,
        selection: selection,
        isCurrent: () => current,
        requestCurrent: _current,
      );

      final pending = load();
      current = false;
      gate.complete(catalog);
      await expectLater(pending, _failure(TavernError.stale));
      await expectLater(load(), _failure(TavernError.stale));
      expect(repository.loads, 1);

      current = true;
      final reader = await load();
      expect(reader.getWorldbookNames(), ['One']);
      current = false;
      expect(reader.getWorldbookNames, _failure(TavernError.stale));
      current = true;
      await expectLater(
        reader.getWorldbook('One', requestCurrent: _current),
        _failure(TavernError.stale),
      );
      expect(repository.saves, 0);
    },
  );

  test('discovery and direct lookup follow the public name boundary', () async {
    final reader = await _single([WorldbookEntry(id: 'entry')]);
    for (final name in [' ', 'x' * 4097, 'a\u0000b']) {
      await expectLater(
        reader.getWorldbook(name, requestCurrent: _current),
        _failure(TavernError.invalid),
      );
      await expectLater(
        _load(
          ResourceCatalogSnapshot(worldbooks: [_book('one', name)]),
          ChatResourceSelection(worldbookIds: ['one']),
        ),
        _failure(TavernError.unavailable),
      );
    }
  });

  test(
    'expired prepare lease cannot publish a reader despite live scope',
    () async {
      final catalog = ResourceCatalogSnapshot(
        worldbooks: [_book('one', 'One')],
      );
      final repository = MemoryResourceCatalogRepository(catalog);
      final gate = Completer<ResourceCatalogSnapshot>();
      repository.loadBarrier = gate.future;
      var requestCurrent = true;
      final pending = ChatCardWorldbookReader.load(
        repository: repository,
        selection: ChatResourceSelection(worldbookIds: ['one']),
        isCurrent: _current,
        requestCurrent: () => requestCurrent,
      );
      requestCurrent = false;
      gate.complete(catalog);
      await expectLater(pending, _failure(TavernError.stale));
      expect(repository.loads, 1);
    },
  );

  test('542-entry full read fails budget but all bounded pages preserve order and UIDs', () async {
    final reader = await _single([
      for (var i = 0; i < 542; i++)
        WorldbookEntry(id: 'entry$i', content: 'x' * 1024),
    ]);
    await expectLater(
      reader.getWorldbook('Selected', requestCurrent: _current),
      _failure(TavernError.limit),
    );
    final values = <Map<String, Object?>>[];
    var offset = 0;
    String? revision;
    var pages = 0;
    do {
      final page = await reader.getWorldbookPage(
        'Selected',
        offset: offset,
        revision: revision,
        requestCurrent: _current,
      );
      expect(page.keys.toSet(), {'entries', 'nextOffset', 'total', 'revision'});
      expect(page['total'], 542);
      expect(
        utf8.encode(jsonEncode(page)).length,
        lessThanOrEqualTo(TavernProtocol.maxBytes),
      );
      final items = (page['entries'] as List).cast<Map<String, Object?>>();
      expect(items.length, inInclusiveRange(1, 64));
      values.addAll(items);
      final token = page['revision'] as String;
      expect(token, matches(RegExp(r'^wb1-[0-9a-f]{32}-0-0-0$')));
      if (revision != null) expect(token, revision);
      revision = token;
      pages++;
      if (page['nextOffset'] == null) break;
      expect(page['nextOffset'], offset + items.length);
      offset = page['nextOffset'] as int;
    } while (pages < 256);
    expect(pages, 9);
    expect(values.length, 542);
    expect(values.map((entry) => entry['uid']), List.generate(542, (i) => i));
    expect(values.every((entry) => entry['content'] == 'x' * 1024), isTrue);
  });

  test(
    'raw document pages retain originalData above the source byte budget',
    () async {
      final content = 'x' * 40000;
      final original = {
        'name': 'Selected',
        'entries': [
          for (var i = 0; i < 128; i++)
            {'id': i, 'keys': <String>[], 'content': content, 'enabled': true},
        ],
      };
      final source = jsonEncode(original);
      expect(utf8.encode(source).length, lessThan(8 * 1024 * 1024));
      final reader = await _load(
        ResourceCatalogSnapshot(
          worldbooks: [
            Worldbook(
              id: 'selected',
              name: 'Selected',
              entries: [],
              source: WorldbookSource(
                document: source,
                projectedName: 'Selected',
              ),
            ),
          ],
        ),
        ChatResourceSelection(characterWorldbookId: 'selected'),
      );
      final chunks = <String>[];
      var offset = 0;
      String? revision;
      var pages = 0;
      while (true) {
        final page = await reader.getWorldbookDocumentPage(
          'Selected',
          offset: offset,
          revision: revision,
          requestCurrent: _current,
        );
        expect(page['offset'], offset);
        expect(page['name'], 'Selected');
        expect(
          utf8.encode(jsonEncode(page)).length,
          lessThanOrEqualTo(TavernProtocol.maxBytes - 4096),
        );
        final token = page['revision'] as String;
        if (revision != null) expect(token, revision);
        revision = token;
        final chunk = page['chunk'] as String;
        chunks.add(chunk);
        pages++;
        expect(pages, lessThan(512));
        if (page['nextOffset'] == null) {
          expect(offset + chunk.length, page['total']);
          break;
        }
        expect(page['nextOffset'], offset + chunk.length);
        offset = page['nextOffset'] as int;
      }
      final encoded = chunks.join();
      expect(encoded.length, greaterThan(8 * 1024 * 1024));
      expect(utf8.encode(encoded).length, greaterThan(8 * 1024 * 1024));
      final projected = jsonDecode(encoded) as Map<String, dynamic>;
      expect(projected['originalData'], original);
      final entries = projected['entries'] as Map<String, dynamic>;
      expect(entries.length, 128);
      expect(
        entries.values.every((entry) => entry['content'] == content),
        isTrue,
      );

      final firstRevision = revision;
      reader.replaceCachedBook(
        'Selected',
        Worldbook(
          id: 'selected',
          name: 'Selected',
          entries: [],
          revision: 1,
          source: WorldbookSource(
            document: jsonEncode({
              'entries': <String, Object?>{},
              'changed': true,
            }),
            projectedName: 'Selected',
          ),
        ),
      );
      await expectLater(
        reader.getWorldbookDocumentPage(
          'Selected',
          offset: 0,
          revision: firstRevision,
          requestCurrent: _current,
        ),
        _failure(TavernError.stale),
      );
      final updated = await reader.getWorldbookDocumentPage(
        'Selected',
        offset: 0,
        requestCurrent: _current,
      );
      expect(jsonDecode(updated['chunk'] as String), {
        'entries': {},
        'changed': true,
      });
    },
  );

  test('raw document pages preserve surrogate pairs and JSON envelope space', () async {
    final prefix = '{"entries":{},"padding":"';
    // Build through jsonEncode so controls are escaped exactly as in imported JSON.
    final source = jsonEncode({
      'entries': <String, Object?>{},
      'padding':
          '${'x' * (ChatCardWorldbookReader.maxDocumentChunkChars - prefix.length - 1)}😀${'\u0001' * 40000}',
    });
    final reader = await _load(
      ResourceCatalogSnapshot(
        worldbooks: [
          Worldbook(
            id: 'selected',
            name: 'Selected',
            entries: [],
            source: WorldbookSource(
              document: source,
              projectedName: 'Selected',
            ),
          ),
        ],
      ),
      ChatResourceSelection(characterWorldbookId: 'selected'),
    );
    final chunks = <String>[];
    var offset = 0;
    String? revision;
    while (true) {
      final page = await reader.getWorldbookDocumentPage(
        'Selected',
        offset: offset,
        revision: revision,
        requestCurrent: _current,
      );
      expect(
        utf8.encode(jsonEncode(page)).length,
        lessThanOrEqualTo(TavernProtocol.maxBytes - 4096),
      );
      final chunk = page['chunk'] as String;
      expect(utf8.decode(utf8.encode(chunk)), chunk);
      if (offset == 0) {
        expect(chunk.length, ChatCardWorldbookReader.maxDocumentChunkChars - 1);
      }
      chunks.add(chunk);
      revision = page['revision'] as String;
      if (page['nextOffset'] == null) break;
      offset = page['nextOffset'] as int;
    }
    expect(chunks.join(), source);
    expect(chunks.length, greaterThan(2));
  });

  test('page dynamically shrinks to byte and node budgets, never truncates one entry', () async {
    final reader = await _single([
      for (var i = 0; i < 64; i++)
        WorldbookEntry(id: 'entry$i', content: 'x' * 32768),
    ]);
    final page = await reader.getWorldbookPage(
      'Selected',
      offset: 0,
      requestCurrent: _current,
    );
    final entries = page['entries'] as List;
    expect(entries.length, inInclusiveRange(1, 7));
    expect(
      entries.every((entry) => (entry as Map)['content'] == 'x' * 32768),
      isTrue,
    );
    expect(page['nextOffset'], entries.length);
    expect(
      utf8.encode(jsonEncode(page)).length,
      lessThanOrEqualTo(TavernProtocol.maxBytes),
    );
    final huge = await _single([
      WorldbookEntry(id: 'huge', content: 'x' * (TavernProtocol.maxBytes + 1)),
    ]);
    await expectLater(
      huge.getWorldbookPage('Selected', offset: 0, requestCurrent: _current),
      _failure(TavernError.limit),
    );
  });

  test(
    'legacy pages count JSON keys and reserve the native reply envelope',
    () async {
      final reader = await _single([WorldbookEntry(id: 'entry')]);
      final page = await reader.getProjectedPage(
        'Selected',
        entries: [
          for (var i = 0; i < 64; i++)
            {'uid': i, for (var key = 0; key < 100; key++) 'field$key': false},
        ],
        options: const {},
        offset: 0,
        requestCurrent: _current,
      );
      expect((page['entries'] as List).length, lessThan(64));
      expect(_wireNodes(page), lessThanOrEqualTo(8192 - 512));
    },
  );

  test(
    'page byte budget leaves room for both native transport envelopes',
    () async {
      final reader = await _single([WorldbookEntry(id: 'entry')]);
      final page = await reader.getProjectedPage(
        'Selected',
        entries: [
          for (var i = 0; i < 64; i++) {'uid': i, 'content': 'x' * 7900},
        ],
        options: const {},
        offset: 0,
        requestCurrent: _current,
      );
      expect(
        utf8.encode(jsonEncode(page)).length,
        lessThanOrEqualTo(TavernProtocol.maxBytes - 4096),
      );
      expect(
        (page['entries'] as List).every(
          (entry) => (entry as Map)['content'] == 'x' * 7900,
        ),
        isTrue,
      );
    },
  );

  test('page revision rejects cross-book, cross-reader and missing continuation identity', () async {
    final catalog = ResourceCatalogSnapshot(
      revision: 12,
      worldbooks: [_book('a', 'A'), _book('b', 'B')],
    );
    final selection = ChatResourceSelection(worldbookIds: ['a', 'b']);
    final reader = await _load(catalog, selection);
    final first = await reader.getWorldbookPage(
      'A',
      offset: 0,
      requestCurrent: _current,
    );
    final token = first['revision'] as String;
    expect(token, contains('-0-12-0'));
    await expectLater(
      reader.getWorldbookPage(
        'B',
        offset: 0,
        revision: token,
        requestCurrent: _current,
      ),
      _failure(TavernError.stale),
    );
    final other = await _load(catalog, selection);
    await expectLater(
      other.getWorldbookPage(
        'A',
        offset: 0,
        revision: token,
        requestCurrent: _current,
      ),
      _failure(TavernError.stale),
    );
    await expectLater(
      reader.getWorldbookPage('A', offset: 1, requestCurrent: _current),
      _failure(TavernError.invalid),
    );
    await expectLater(
      reader.getWorldbookPage(
        'A',
        offset: 2,
        revision: token,
        requestCurrent: _current,
      ),
      _failure(TavernError.invalid),
    );
    await expectLater(
      reader.getWorldbookPage('A', offset: -1, requestCurrent: _current),
      _failure(TavernError.invalid),
    );
    final finished = await reader.getWorldbookPage(
      'A',
      offset: 1,
      revision: token,
      requestCurrent: _current,
    );
    expect(finished['entries'], isEmpty);
    expect(finished['nextOffset'], isNull);
    final empty = await _single([]);
    final emptyPage = await empty.getWorldbookPage(
      'Selected',
      offset: 0,
      requestCurrent: _current,
    );
    expect(emptyPage['entries'], isEmpty);
    expect(emptyPage['nextOffset'], isNull);
    expect(emptyPage['total'], 0);
  });

  test('page keeps imported UID reservations across page boundaries and checks lease', () async {
    final reader = await _single([
      for (var i = 0; i < 64; i++) WorldbookEntry(id: 'native$i'),
      WorldbookEntry(
        id: 'imported',
        compatibility: WorldbookEntryCompatibility(sourceKey: '0'),
      ),
    ]);
    final first = await reader.getWorldbookPage(
      'Selected',
      offset: 0,
      requestCurrent: _current,
    );
    expect(((first['entries'] as List).first as Map)['uid'], 1);
    final next = await reader.getWorldbookPage(
      'Selected',
      offset: 64,
      revision: first['revision'] as String,
      requestCurrent: _current,
    );
    expect(((next['entries'] as List).single as Map)['uid'], 0);
    var checks = 0;
    await expectLater(
      reader.getWorldbookPage(
        'Selected',
        offset: 0,
        requestCurrent: () => checks++ == 0,
      ),
      _failure(TavernError.stale),
    );
    final tooMany = await _single([
      for (var i = 0; i < 1001; i++) WorldbookEntry(id: 'e$i'),
    ]);
    await expectLater(
      tooMany.getWorldbookPage('Selected', offset: 0, requestCurrent: _current),
      _failure(TavernError.limit),
    );
  });

  test('rejects a request that expires during entry projection', () async {
    final reader = await _single([WorldbookEntry(id: 'entry')]);
    var checks = 0;
    await expectLater(
      reader.getWorldbook('Selected', requestCurrent: () => checks++ == 0),
      _failure(TavernError.stale),
    );
    expect(
      await reader.getWorldbook('Selected', requestCurrent: _current),
      hasLength(1),
    );
  });
}

Worldbook _book(String id, String name) => Worldbook(
  id: id,
  name: name,
  entries: [WorldbookEntry(id: 'entry', content: id)],
);

Future<ChatCardWorldbookReader> _load(
  ResourceCatalogSnapshot catalog,
  ChatResourceSelection selection,
) => ChatCardWorldbookReader.load(
  repository: MemoryResourceCatalogRepository(catalog),
  selection: selection,
  isCurrent: _current,
  requestCurrent: _current,
);

Future<ChatCardWorldbookReader> _single(List<WorldbookEntry> entries) => _load(
  ResourceCatalogSnapshot(
    worldbooks: [Worldbook(id: 'selected', name: 'Selected', entries: entries)],
  ),
  ChatResourceSelection(characterWorldbookId: 'selected'),
);

Matcher _failure(TavernError code) =>
    throwsA(isA<TavernFailure>().having((error) => error.code, 'code', code));

int _wireNodes(Object? value) {
  if (value is Map) {
    return 1 +
        value.length +
        value.values.fold<int>(0, (count, child) => count + _wireNodes(child));
  }
  if (value is List) {
    return 1 + value.fold<int>(0, (count, child) => count + _wireNodes(child));
  }
  return 1;
}

bool _current() => true;
