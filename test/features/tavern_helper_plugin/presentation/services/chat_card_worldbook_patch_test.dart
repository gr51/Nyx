// 验证世界书无损编辑、一次性共享确认、并发冲突及可信发布取消边界。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/services/chat_card_worldbook_patch.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_protocol.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_resource_dto_mapper.dart';

import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  test('native generated UIDs remain stable and cannot be reordered', () async {
    final fixture = _Fixture(
      Worldbook(
        id: 'book',
        name: 'Native fake',
        revision: 2,
        entries: [
          WorldbookEntry(id: 'native-a', content: 'A'),
          WorldbookEntry(id: 'native-b', content: 'B'),
        ],
      ),
    );
    final entries = fixture.payload;
    expect(entries.map((entry) => entry['uid']), [0, 1]);
    entries.first['content'] = 'Edited native';
    final edit = await fixture.prepare(entries);
    expect(edit.after.entries.map((entry) => entry.id), [
      'native-a',
      'native-b',
    ]);
    expect(TavernResourceDtoMapper.worldbookEntries(edit.after), entries);
    expect(edit.after.source, isNull);
  });

  test(
    'approval revocation while publication waits prevents the write',
    () async {
      final fixture = _Fixture(_book());
      fixture.publisherBarrier = Completer<void>();
      final edit = await fixture.changed();
      final approval = fixture.approve(edit);
      final pending = fixture.patch.commit(edit, approval: approval);
      await fixture.publisherEntered.future;
      approval.revoke();
      final assertion = expectLater(pending, _failure(TavernError.stale));
      fixture.publisherBarrier!.complete();
      await assertion;
      expect(fixture.repository.saves, 0);
    },
  );

  test(
    'publisher cannot fabricate success without invoking repository CAS',
    () async {
      final fixture = _Fixture(_book(), fabricatePublication: true);
      final edit = await fixture.changed();
      await expectLater(
        fixture.patch.commit(edit, approval: fixture.approve(edit)),
        _failure(TavernError.unavailable),
      );
      expect(fixture.repository.saves, 0);
    },
  );

  test(
    'unchanged DTO retains opaque source and normalized hidden values',
    () async {
      final fixture = _Fixture(_book(opaque: true));
      final edit = await fixture.prepare();
      expect(edit.after, edit.before);
      expect(edit.hasChanges, isFalse);
      expect(
        WorldbookMapper.decode(WorldbookMapper.encode(edit.after)),
        edit.before,
      );
      expect(
        exportStWorldbookDocument(edit.after),
        exportStWorldbookDocument(edit.before),
      );
      expect(
        TavernResourceDtoMapper.worldbookEntries(edit.after).first['uid'],
        71,
      );
      final token = fixture.approve(edit);
      await fixture.patch.commit(edit, approval: token);
      expect(fixture.repository.saves, 0);
      expect(fixture.publisherCalls, 0);
    },
  );

  test('supported updates preserve provenance and opaque data through existing mappers', () async {
    final fixture = _Fixture(_book());
    final entries = fixture.payload;
    final first = entries.first;
    first['name'] = 'Edited title';
    first['content'] = 'Updated fake text';
    first['enabled'] = false;
    first['probability'] = 43;
    first['strategy'] = {
      'type': 'constant',
      'keys': ['new primary'],
      'keys_secondary': {
        'logic': 'not_any',
        'keys': ['new secondary'],
      },
      'scan_depth': 6,
    };
    first['position'] = {
      'type': 'at_depth',
      'role': 'assistant',
      'depth': 8,
      'order': 456,
    };
    first['recursion'] = {
      'prevent_incoming': true,
      'prevent_outgoing': true,
      'delay_until': 2.5,
    };
    first['effect'] = {'sticky': 3, 'cooldown': 4, 'delay': 5};
    final edit = await fixture.prepare(entries);
    final changed = edit.after.entries.first;
    final old = edit.before.entries.first;
    expect(changed.id, old.id);
    expect(changed.compatibility.document, old.compatibility.document);
    expect(changed.compatibility.sourceKey, old.compatibility.sourceKey);
    expect(changed.group, old.group);
    expect(changed.caseSensitive, old.caseSensitive);
    expect(changed.matchWholeWords, old.matchWholeWords);
    expect(changed.name, 'Edited title');
    expect(changed.content, 'Updated fake text');
    expect(changed.enabled, isFalse);
    expect(changed.constant, isTrue);
    expect(changed.keys, ['new primary']);
    expect(changed.secondaryKeys, ['new secondary']);
    expect(changed.logic, WorldbookKeyLogic.notAny);
    expect(changed.scanDepth, 6);
    expect(changed.position, WorldbookPosition.atDepth);
    expect(changed.role, PromptRole.assistant);
    expect(changed.depth, 8);
    expect(changed.order, 456);
    expect(changed.probability, 43);
    expect(changed.compatibility.useProbability, isTrue);
    expect(changed.excludeRecursion, isTrue);
    expect(changed.preventRecursion, isTrue);
    expect(changed.recursionDelayLevel, 2.5);
    expect([changed.sticky, changed.cooldown, changed.delay], [3, 4, 5]);
    expect(edit.after.source, same(edit.before.source));
    expect(
      WorldbookMapper.decode(WorldbookMapper.encode(edit.after)),
      edit.after,
    );
    final exported = exportStWorldbookDocument(edit.after);
    final raw = (exported['entries'] as Map)['original-slot'] as Map;
    expect(raw['uid'], 71);
    expect(raw['extra'], {
      'opaque': ['retained', 9],
    });
    expect(raw['vendor_field'], {'nested': true});
    expect(exported['vendor_book'], ['preserved']);
    expect(TavernResourceDtoMapper.worldbookEntries(edit.after), entries);
    expect(fixture.repository.saves, 0);
  });

  test(
    'strict public fields reject unknown, missing and unsupported edits',
    () async {
      final mutations = <void Function(Map<String, dynamic>)>[
        (entry) => entry['extra'] = {'opaque': 'changed'},
        (entry) => entry['sourceKey'] = 'other',
        (entry) => entry.remove('name'),
        (entry) => (entry['strategy'] as Map)['unknown'] = true,
        (entry) => (entry['strategy'] as Map)['type'] = 'vectorized',
        (entry) => (entry['strategy'] as Map)['keys'] = [
          {'source': '.*', 'flags': 'i'},
        ],
        (entry) => (entry['position'] as Map)['type'] = 'outlet',
        (entry) => entry['probability'] = 101,
        (entry) => entry['enabled'] = 'false',
        (entry) => (entry['effect'] as Map)['sticky'] = -1,
        (entry) => (entry['effect'] as Map)['sticky'] = 0,
        (entry) => (entry['recursion'] as Map)['delay_until'] = 0,
      ];
      for (final mutate in mutations) {
        final fixture = _Fixture(_book());
        final entries = fixture.payload;
        mutate(entries.first);
        await expectLater(
          fixture.prepare(entries),
          throwsA(isA<TavernFailure>()),
        );
        expect(fixture.repository.saves, 0);
      }
      final fixture = _Fixture(_book(opaque: true));
      final entries = fixture.payload;
      (entries.first['strategy'] as Map)['type'] = 'selective';
      await expectLater(
        fixture.prepare(entries),
        _failure(TavernError.unavailable),
      );
    },
  );

  test('duplicate UID, rekey, entry removal and order change fail', () async {
    for (final mutation in <void Function(List<Map<String, dynamic>>)>[
      (entries) => entries[1]['uid'] = entries[0]['uid'],
      (entries) => entries.first['uid'] = 999,
      (entries) => entries.removeLast(),
      (entries) => entries.insert(0, entries.removeLast()),
    ]) {
      final fixture = _Fixture(_book());
      final entries = fixture.payload;
      mutation(entries);
      await expectLater(
        fixture.prepare(entries),
        _failure(TavernError.invalid),
      );
    }
  });

  test(
    'duplicate imported UID and missing source provenance fail closed',
    () async {
      final book = _book();
      final original = book.entries.first;
      await expectLater(
        _Fixture(_book(duplicateUid: true)).prepare(_payload(book)),
        _failure(TavernError.unavailable),
      );
      for (final changed in [
        original.copyWith(id: 'another-entry'),
        original.copyWith(
          compatibility: WorldbookEntryCompatibility(
            document: original.compatibility.document,
            sourceKey: 'missing-slot',
          ),
        ),
      ]) {
        final broken = book.copyWith(entries: [original, changed]);
        final fixture = _Fixture(broken);
        await expectLater(
          fixture.prepare(_payload(book)),
          _failure(TavernError.unavailable),
        );
      }
    },
  );

  test('prepared input is detached before asynchronous read', () async {
    final fixture = _Fixture(_book());
    final barrier = Completer<ResourceCatalogSnapshot>();
    fixture.repository.loadBarrier = barrier.future;
    final entries = fixture.payload;
    entries.first['content'] = 'Captured edit';
    final pending = fixture.prepare(entries);
    entries.first['content'] = 'Late mutation';
    barrier.complete(fixture.repository.catalog);
    expect((await pending).after.entries.first.content, 'Captured edit');
  });

  test(
    'selection/context/request guards reject stale drafts before writes',
    () async {
      for (final revoke in <void Function(_Fixture)>[
        (fixture) => fixture.currentContext = Object(),
        (fixture) => fixture.selection = const ChatResourceSelection.empty(),
        (fixture) => fixture.current = false,
        (fixture) => fixture.requestCurrent = false,
      ]) {
        final fixture = _Fixture(_book());
        final edit = await fixture.changed();
        final approval = fixture.approve(edit);
        revoke(fixture);
        await expectLater(
          fixture.patch.commit(edit, approval: approval),
          _failure(TavernError.stale),
        );
        expect(fixture.repository.saves, 0);
      }
    },
  );

  test(
    'unselected book and stale initial catalog/book revisions are rejected',
    () async {
      final fixture = _Fixture(_book());
      fixture.selection = const ChatResourceSelection.empty();
      await expectLater(fixture.prepare(), _failure(TavernError.denied));
      fixture.selection = ChatResourceSelection(worldbookIds: ['book']);
      fixture.repository.catalog = ResourceCatalogSnapshot(
        revision: 5,
        worldbooks: [fixture.book],
      );
      await expectLater(fixture.prepare(), _conflict);
      fixture.repository.catalog = ResourceCatalogSnapshot(
        revision: 4,
        worldbooks: [fixture.book.withRevision(3)],
      );
      await expectLater(fixture.prepare(), _conflict);
    },
  );

  test(
    'concurrent unrelated catalog change invalidates prepared approval',
    () async {
      final fixture = _Fixture(_book());
      final edit = await fixture.changed();
      final approval = fixture.approve(edit);
      fixture.repository.catalog = ResourceCatalogSnapshot(
        revision: 5,
        worldbooks: [
          fixture.book,
          Worldbook(id: 'other', name: 'Other', entries: []),
        ],
      );
      await expectLater(
        fixture.patch.commit(edit, approval: approval),
        _conflict,
      );
      expect(fixture.repository.saves, 0);
      expect(fixture.publisherCalls, 0);
    },
  );

  test('approval is explicit, draft-bound, revocable and one-use', () async {
    final fixture = _Fixture(_book());
    final first = await fixture.changed();
    final second = await fixture.changed();
    expect(
      () => fixture.patch.approve(first, confirmedSharedMutation: false),
      _failure(TavernError.denied),
    );
    final token = fixture.approve(first);
    await expectLater(
      fixture.patch.commit(second, approval: token),
      _failure(TavernError.denied),
    );
    token.revoke();
    await expectLater(
      fixture.patch.commit(first, approval: token),
      _failure(TavernError.denied),
    );
    final approved = fixture.approve(first);
    final saved = await fixture.patch.commit(first, approval: approved);
    expect(saved.worldbooks.first.entries.first.content, 'Approved edit');
    expect(fixture.repository.saves, 1);
    expect(fixture.publisherCalls, 1);
    await expectLater(
      fixture.patch.commit(first, approval: approved),
      _failure(TavernError.denied),
    );
  });

  test(
    'missing publisher is unavailable and never calls unguarded update',
    () async {
      final fixture = _Fixture(_book(), withPublisher: false);
      final edit = await fixture.changed();
      await expectLater(
        fixture.patch.commit(edit, approval: fixture.approve(edit)),
        _failure(TavernError.unavailable),
      );
      expect(fixture.repository.saves, 0);
    },
  );

  test(
    'trusted scoped writer rechecks cancellation after its queued wait',
    () async {
      final fixture = _Fixture(_book());
      fixture.publisherBarrier = Completer<void>();
      final edit = await fixture.changed();
      final pending = fixture.patch.commit(
        edit,
        approval: fixture.approve(edit),
      );
      await fixture.publisherEntered.future;
      edit.revoke();
      final assertion = expectLater(pending, _failure(TavernError.stale));
      fixture.publisherBarrier!.complete();
      await assertion;
      expect(fixture.repository.saves, 0);
    },
  );

  test(
    'trusted publication catalog guard rejects race after the fresh read',
    () async {
      final fixture = _Fixture(_book());
      fixture.publisherBarrier = Completer<void>();
      final edit = await fixture.changed();
      final pending = fixture.patch.commit(
        edit,
        approval: fixture.approve(edit),
      );
      await fixture.publisherEntered.future;
      fixture.repository.catalog = ResourceCatalogSnapshot(
        revision: 5,
        worldbooks: [fixture.book],
      );
      final assertion = expectLater(pending, _conflict);
      fixture.publisherBarrier!.complete();
      await assertion;
      expect(fixture.repository.saves, 0);
    },
  );

  test('memory repository guarded update gates publication and checks catalog revision', () async {
    final fixture = _Fixture(_book());
    final before = fixture.repository.catalog;
    var gates = 0;
    await expectLater(
      fixture.repository.updateGuarded(
        fixture.book,
        expectedRevision: before.revision,
        checkCurrent: () {
          gates++;
          throw StateError('revoked');
        },
      ),
      throwsStateError,
    );
    expect(gates, 1);
    expect(fixture.repository.catalog, same(before));
    await expectLater(
      fixture.repository.updateGuarded(
        fixture.book,
        expectedRevision: before.revision + 1,
        checkCurrent: () => gates++,
      ),
      _conflict,
    );
    expect(gates, 1);
    expect(fixture.repository.catalog, same(before));
  });

  test('repository CAS conflict propagates, never reports success', () async {
    final fixture = _Fixture(_book());
    final edit = await fixture.changed();
    fixture.repository.saveFailure = ResourceCatalogIssue.conflict;
    await expectLater(
      fixture.patch.commit(edit, approval: fixture.approve(edit)),
      _conflict,
    );
    expect(fixture.repository.catalog.worldbooks.single, fixture.book);
  });
}

final class _Fixture {
  _Fixture(
    this.book, {
    bool withPublisher = true,
    this.fabricatePublication = false,
  }) {
    repository = MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(revision: 4, worldbooks: [book]),
    );
    patch = ChatCardWorldbookPatch(
      repository: repository,
      currentContextIdentity: () => currentContext,
      currentSelection: () => selection,
      isCurrent: () => current,
      publishGuarded: withPublisher ? _publish : null,
    );
  }
  final Worldbook book;
  final bool fabricatePublication;
  final Object capturedContext = Object();
  late Object currentContext = capturedContext;
  ChatResourceSelection selection = ChatResourceSelection(
    worldbookIds: ['book'],
  );
  bool current = true;
  bool requestCurrent = true;
  late final MemoryResourceCatalogRepository repository;
  late final ChatCardWorldbookPatch patch;
  int publisherCalls = 0;
  final publisherEntered = Completer<void>();
  Completer<void>? publisherBarrier;
  List<Map<String, dynamic>> get payload => _payload(book);

  Future<ChatCardWorldbookPreparedEdit> prepare([Object? entries]) =>
      patch.prepare(
        contextIdentity: capturedContext,
        selection: selection,
        bookId: book.id,
        expectedCatalogRevision: 4,
        expectedBookRevision: 2,
        entries: entries ?? payload,
        requestCurrent: () => requestCurrent,
      );

  Future<ChatCardWorldbookPreparedEdit> changed() {
    final entries = payload;
    entries.first['content'] = 'Approved edit';
    return prepare(entries);
  }

  ChatCardWorldbookApproval approve(ChatCardWorldbookPreparedEdit edit) =>
      patch.approve(edit, confirmedSharedMutation: true);

  // The fake repository publishes synchronously when update is invoked. This
  // guard is valid for this fake ONLY, not the real asynchronous file store.
  Future<ResourceCatalogSnapshot> _publish({
    required int expectedCatalogRevision,
    required void Function() checkCurrent,
    required Future<ResourceCatalogSnapshot> Function() update,
  }) async {
    publisherCalls++;
    publisherEntered.complete();
    if (publisherBarrier != null) await publisherBarrier!.future;
    checkCurrent();
    if (repository.catalog.revision != expectedCatalogRevision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    if (fabricatePublication) return repository.catalog;
    return update();
  }
}

Worldbook _book({bool opaque = false, bool duplicateUid = false}) {
  var next = 0;
  return importStWorldbook(
    utf8.encode(
      jsonEncode({
        'name': 'Fake worldbook',
        'vendor_book': ['preserved'],
        'entries': {
          'original-slot': {
            'uid': 71,
            'comment': 'Fake entry',
            'content': 'Fake content',
            'key': ['old key'],
            'group': 'retained-group',
            'caseSensitive': true,
            'matchWholeWords': true,
            'useProbability': false,
            'probability': 23,
            'sticky': 0,
            'extra': {
              'opaque': ['retained', 9],
            },
            'vendor_field': {'nested': true},
            if (opaque) ...{
              'vectorized': true,
              'position': 7,
              'outletName': 'fake-outlet',
              'automationId': 'fake-automation',
            },
          },
          'other-slot': {
            'uid': duplicateUid ? 71 : 9,
            'content': 'Second fake entry',
          },
        },
      }),
    ),
    name: 'Fake worldbook',
    id: 'book',
    newId: () => 'entry-${next++}',
  ).withRevision(2);
}

List<Map<String, dynamic>> _payload(Worldbook book) => (jsonDecode(
  jsonEncode(TavernResourceDtoMapper.worldbookEntries(book)),
) as List).cast<Map<String, dynamic>>();

Matcher _failure(TavernError code) =>
    throwsA(isA<TavernFailure>().having((error) => error.code, 'code', code));
final _conflict = throwsA(
  isA<ResourceCatalogException>().having(
    (error) => error.issue,
    'issue',
    ResourceCatalogIssue.conflict,
  ),
);
