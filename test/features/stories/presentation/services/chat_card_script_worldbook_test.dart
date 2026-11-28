// 验证角色卡只读世界书接口只读取当前会话选择，并在异步读取后拒绝失效租约。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/domain/models/prompt_generation_mode.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_worldbook_settings.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_script_host.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'prepares current catalog once and reads modern entries with a lease',
    () async {
      final f = await _fixture();
      expect(f.worldbookSnapshot['status'], 'unavailable');
      await expectLater(
        f.call('worldbook.get', {'name': 'Primary'}),
        throwsStateError,
      );
      await Future.wait([
        f.host.prepareWorldbooks(),
        f.host.prepareWorldbooks(),
      ]);
      expect(f.resources.loads, 1);
      expect(f.worldbookSnapshot, {
        'status': 'ready',
        'names': ['Primary', 'Additional'],
        'character': {'primary': 'Primary', 'additional': <String>[]},
        'chat': {'status': 'ready', 'name': 'Additional'},
      });
      final entries =
          await f.call('worldbook.get', {'name': 'Primary'}) as List;
      expect(entries.single, containsPair('uid', 42));
      expect(
        entries.single,
        containsPair('content', 'Actual selected content'),
      );
      expect(
        entries.single,
        containsPair('position', {
          'type': 'at_depth',
          'role': 'user',
          'depth': 3,
          'order': 100,
        }),
      );
      await expectLater(
        f.call('worldbook.get', {'name': 'Not selected'}),
        throwsStateError,
      );
      await expectLater(
        f.call('worldbook.get', {'name': 'Primary', 'global': true}),
        throwsStateError,
      );
      await expectLater(
        f.host.dispatch(
          'worldbook.get',
          {'name': 'Primary'},
          messageIndex: 0,
          documentId: 'unleased',
        ),
        throwsStateError,
      );
      expect(f.resources.saves, 0);
    },
  );

  test('modern page wire preserves legacy array and rejects invalid continuation fields', () async {
    final f = await _fixture();
    await f.host.prepareWorldbooks();
    final page =
        await f.call('worldbook.get', {'name': 'Primary', 'offset': 0}) as Map;
    expect(page.keys.toSet(), {'entries', 'nextOffset', 'total', 'revision'});
    expect((page['entries'] as List).single, containsPair('uid', 42));
    expect(page['nextOffset'], isNull);
    expect(page['total'], 1);
    expect(page['revision'], isA<String>());
    expect(await f.call('worldbook.get', {'name': 'Primary'}), isA<List>());
    for (final params in <Map<String, Object?>>[
      {'name': 'Primary', 'offset': 0.5},
      {'name': 'Primary', 'offset': -1},
      {'name': 'Primary', 'offset': 1001},
      {'name': 'Primary', 'offset': 1},
      {'name': 'Primary', 'offset': 0, 'revision': null},
      {'name': 'Primary', 'offset': 0, 'revision': 1},
      {'name': 'Primary', 'revision': page['revision']},
      {'name': 'Primary', 'offset': 0, 'extra': true},
      {'name': 'Additional', 'offset': 0, 'revision': page['revision']},
    ]) {
      await expectLater(f.call('worldbook.get', params), throwsStateError);
    }
    final pending = f.call('worldbook.get', {
      'name': 'Primary',
      'offset': 0,
      'revision': page['revision'],
    });
    final rejected = expectLater(pending, throwsStateError);
    f.resources.notifyChanged();
    await rejected;
  });

  test('failed prepare leaves the regular card snapshot available', () async {
    final f = await _fixture();
    f.resources.failLoad = true;
    await f.host.prepareWorldbooks();
    expect(f.worldbookSnapshot['status'], 'unavailable');
    expect(f.host.snapshot()['messages'], isNotEmpty);
    await expectLater(
      f.call('worldbook.get', {'name': 'Primary'}),
      throwsStateError,
    );
  });

  testWidgets(
    'late completion after preparation deadline cannot install discovery',
    (tester) async {
      // Session initialization schedules real event-queue work. Finish it
      // outside the widget clock; only the host deadline belongs to fake time.
      final f = (await tester.runAsync(_fixture))!;
      final gate = Completer<ResourceCatalogSnapshot>();
      f.resources.loadBarrier = gate.future;
      var completed = false;
      unawaited(f.host.prepareWorldbooks().then((_) => completed = true));
      await tester.pump(const Duration(seconds: 5));
      expect(
        completed,
        isTrue,
        reason: 'Preparation must finish at its deadline',
      );
      gate.complete(f.resources.catalog);
      await tester.pump();
      expect(f.worldbookSnapshot['status'], 'unavailable');
      await tester.runAsync(() async {
        await expectLater(
          f.call('worldbook.get', {'name': 'Primary'}),
          throwsStateError,
        );
      });
    },
  );

  for (final change in ['catalog', 'selection', 'settings']) {
    test('$change invalidates the prepared scope permanently', () async {
      final f = await _fixture();
      await f.host.prepareWorldbooks();
      expect(f.worldbookSnapshot['status'], 'ready');
      switch (change) {
        case 'catalog':
          f.resources.notifyChanged();
        case 'selection':
          expect(
            f.model.setResources(
              f.model.captureSettings()!,
              const ChatResourceSelection.empty(),
            ),
            isTrue,
          );
        case 'settings':
          expect(
            f.model.setWorldbookSettings(
              f.model.captureSettings()!,
              ChatWorldbookSettings(scanDepth: 7),
            ),
            isTrue,
          );
      }
      await Future<void>.delayed(Duration.zero);
      expect(f.resourceChanges, 1);
      expect(f.worldbookSnapshot['status'], 'unavailable');
      await f.host.prepareWorldbooks();
      await expectLater(
        f.call('worldbook.get', {'name': 'Primary'}),
        throwsStateError,
      );
      expect(f.resources.loads, 1);
    });
  }

  test('catalog invalidation withdraws an in-flight modern result', () async {
    final f = await _fixture();
    await f.host.prepareWorldbooks();
    final result = f.call('worldbook.get', {'name': 'Primary'});
    final rejected = expectLater(result, throwsStateError);
    f.resources.notifyChanged();
    await rejected;
    expect(f.worldbookSnapshot['status'], 'unavailable');
  });

  test(
    'catalog changes during preparation prevent even late success',
    () async {
      final f = await _fixture();
      final gate = Completer<ResourceCatalogSnapshot>();
      f.resources.loadBarrier = gate.future;
      final prepared = f.host.prepareWorldbooks();
      f.resources.notifyChanged();
      gate.complete(f.resources.catalog);
      await prepared;
      expect(f.resourceChanges, 1);
      expect(f.worldbookSnapshot['status'], 'unavailable');
    },
  );

  test('disposed host stops observing catalog and cannot be revived', () async {
    final f = await _fixture();
    await f.host.prepareWorldbooks();
    f.host.dispose();
    f.resources.notifyChanged();
    await Future<void>.delayed(Duration.zero);
    expect(f.resourceChanges, 0);
    expect(f.host.snapshot, throwsStateError);
    await expectLater(
      f.call('worldbook.get', {'name': 'Primary'}),
      throwsStateError,
    );
  });

  test('legacy flat DTO uses real selected entries and imported UID', () async {
    final f = await _fixture();
    final result = await f.call('worldbook.entries', {
      'name': 'Primary',
      'options': {},
    }) as List;
    final entry = result.single as Map;
    expect(entry['uid'], 42);
    expect(entry['comment'], 'Greeting');
    expect(entry['content'], 'Actual selected content');
    expect(entry['type'], 'selective');
    expect(entry['position'], 'at_depth_as_user');
    expect(entry['depth'], 3);
    expect(entry['keys'], ['hello']);
    expect(entry['filters'], ['friend']);
    expect(entry['logic'], 'and_all');
    expect(entry['case_sensitive'], 'same_as_global');
    expect(entry.containsKey('strategy'), isFalse);
    expect(f.resources.lastCharacter, 'synthetic-character');
    expect(f.resources.lastPreset, 'selected-preset');
    expect(f.resources.lastDefault, isFalse);
    expect(f.resources.saves, 0);
    expect(f.generation.calls, isEmpty);
    expect(
      await f.call('worldbook.entries', {
        'name': 'Primary',
        'options': <Object?, Object?>{
          'filter': <Object?, Object?>{'enabled': false},
        },
      }),
      isEmpty,
    );
  });

  test('character lookup exposes only current selected primary and additional books', () async {
    final f = await _fixture();
    expect(await f.call('worldbook.character', {'options': {}}), {
      'primary': 'Primary',
      'additional': ['Additional'],
    });
    await expectLater(
      f.call('worldbook.character', {
        'options': {'name': 'Other'},
      }),
      throwsStateError,
    );
    await expectLater(
      f.call('worldbook.entries', {'name': 'Not selected'}),
      throwsStateError,
    );
    await expectLater(
      f.call('worldbook.entries', {'name': 'Missing'}),
      throwsStateError,
    );
    final session = f.model.currentSession!;
    session.resources = ChatResourceSelection();
    expect(await f.call('worldbook.character', {}), {
      'primary': null,
      'additional': [],
    });
    await expectLater(
      f.call('worldbook.entries', {'name': 'Primary'}),
      throwsStateError,
    );
  });

  test(
    'settings state only truthful session fields and UTF16 budget',
    () async {
      final f = await _fixture();
      f.model.currentSession!.worldbookSettings = ChatWorldbookSettings(
        scanDepth: 7,
        characterBudget: 4000,
      );
      final settings = await f.call('worldbook.settings', {}) as Map;
      expect(settings['scan_depth'], 7);
      expect(settings['nyx_character_budget'], 4000);
      expect(settings['nyx_scope'], 'session');
      expect(settings['recursive'], isTrue);
      for (final unavailable in [
        'selected_global_lorebooks',
        'budget_cap',
        'context_percentage',
        'insertion_strategy',
        'overflow_alert',
      ]) {
        expect(settings.containsKey(unavailable), isFalse);
      }
      await expectLater(
        f.call('worldbook.settings', {'global': true}),
        throwsStateError,
      );
    },
  );

  for (final change in ['authorization', 'renderer', 'selection', 'session']) {
    test('read rejects $change changes while resource IO is pending', () async {
      final f = await _fixture();
      final gate = Completer<ResourceCatalogSnapshot>();
      f.resources.loadBarrier = gate.future;
      final pending = f.call('worldbook.entries', {'name': 'Primary'});
      final rejected = expectLater(pending, throwsStateError);
      switch (change) {
        case 'authorization':
          f.authorized = false;
        case 'renderer':
          f.current = false;
        case 'selection':
          f.model.currentSession!.resources =
              const ChatResourceSelection.empty();
        case 'session':
          f.model.openSession('session-other');
      }
      gate.complete(f.resources.catalog);
      await rejected;
      expect(f.resources.saves, 0);
    });
  }

  test(
    'missing entries, ambiguity and mutation methods are unavailable',
    () async {
      final f = await _fixture();
      final duplicate = Worldbook(
        id: 'duplicate',
        name: 'Primary',
        entries: [],
      );
      f.resources.catalog = ResourceCatalogSnapshot(
        worldbooks: [...f.resources.catalog.worldbooks, duplicate],
      );
      f.model.currentSession!.resources = ChatResourceSelection(
        characterWorldbookId: 'primary',
        worldbookIds: ['duplicate'],
      );
      await expectLater(
        f.call('worldbook.entries', {'name': 'Primary'}),
        throwsStateError,
      );
      await expectLater(f.call('worldbook.set', {}), throwsStateError);
      f.resources.failLoad = true;
      await expectLater(f.call('worldbook.character', {}), throwsStateError);
      expect(f.resources.saves, 0);
    },
  );
}

Future<_Fixture> _fixture() async {
  final resources = _Catalog(
    ResourceCatalogSnapshot(
      worldbooks: [
        Worldbook(
          id: 'primary',
          name: 'Primary',
          entries: [
            WorldbookEntry(
              id: 'greeting',
              name: 'Greeting',
              content: 'Actual selected content',
              keys: ['hello'],
              secondaryKeys: ['friend'],
              logic: WorldbookKeyLogic.andAll,
              position: WorldbookPosition.atDepth,
              role: PromptRole.user,
              depth: 3,
              compatibility: WorldbookEntryCompatibility(sourceKey: '42'),
            ),
          ],
        ),
        Worldbook(id: 'additional', name: 'Additional', entries: []),
        Worldbook(id: 'unselected', name: 'Not selected', entries: []),
      ],
    ),
  );
  final sessions = MemoryChatSessionRepository();
  sessions.records['session-card'] = storageSnapshot(id: 'session-card');
  sessions.records['session-other'] = storageSnapshot(id: 'session-other');
  final generation = MemoryChatGenerationRepository();
  final model = ChatViewModel(
    connections: MemoryModelConnectionRepository(),
    generation: generation,
    sessions: sessions,
    resources: resources,
  );
  await model.ready;
  model.openSession('session-card');
  model.currentSession!.resources = ChatResourceSelection(
    presetMode: ChatPresetMode.selected,
    presetId: 'selected-preset',
    characterWorldbookId: 'primary',
    worldbookIds: ['additional'],
  );
  final fixture = _Fixture(model, resources, generation);
  addTearDown(() async {
    fixture.host.dispose();
    await model.flush();
    model.dispose();
    await generation.dispose();
  });
  return fixture;
}

final class _Fixture {
  _Fixture(this.model, this.resources, this.generation) {
    host = ChatCardScriptHost(
      chat: model,
      isCurrent: () => true,
      isAuthorized: () => authorized,
      onResourcesChanged: () => resourceChanges++,
    );
  }
  final ChatViewModel model;
  final _Catalog resources;
  final MemoryChatGenerationRepository generation;
  late final ChatCardScriptHost host;
  bool authorized = true;
  bool current = true;
  int resourceChanges = 0;
  Map get worldbookSnapshot =>
      (host.snapshot()['context'] as Map)['worldbooks'] as Map;
  Future<Object?> call(String method, Map<String, Object?> params) =>
      host.dispatch(
        method,
        params,
        messageIndex: 0,
        documentId: 'readonly',
        requestCurrent: () => current,
      );
}

final class _Catalog extends MemoryResourceCatalogRepository {
  _Catalog(super.catalog);
  String? lastCharacter;
  String? lastPreset;
  bool? lastDefault;
  @override
  Future<ResourceCatalogSnapshot> loadForCharacter({
    required String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) {
    lastCharacter = characterId;
    lastPreset = presetId;
    lastDefault = useDefaultPreset;
    return load();
  }
}
