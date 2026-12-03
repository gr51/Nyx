// 验证应用回收站路由的真实恢复接线、五类快照校验、幂等重试和失败保留。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/routes.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/data/services/preset_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/regex_rule_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/presentation/view_models/workshop_resources_view_model.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/character_card_document_editor.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/trash/data/repositories/local_trash_repository.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';
import 'package:nyx/features/trash/presentation/pages/trash_page.dart';

import '../support/memory_character_repository.dart';
import '../support/memory_restorable_character_repository.dart';
import '../support/memory_chat_session_repository.dart';
import '../support/memory_chat_generation_repository.dart';
import '../support/memory_model_connection_repository.dart';
import '../support/memory_persona_repository.dart';
import '../support/memory_plugin_package_repository.dart';
import '../support/memory_resource_catalog_repository.dart';

void main() {
  for (final category in TrashItemCategory.values) {
    testWidgets('${category.name}: route restores and removes only its snapshot', (
      tester,
    ) async {
      final fixture = _Fixture(category);
      await _openTrash(tester, fixture);
      expect(find.text('暂不支持恢复，可永久删除'), findsNothing);
      await _restore(tester, fixture.item);

      expect(fixture.trash.items, isEmpty);
      expect(find.text('回收站为空'), findsOneWidget);
      fixture.expectRestored();
      // 模拟目标已写入但回收站清理失败后的再次恢复。
      fixture.trash.items.add(fixture.item);
      await _reopenTrash(tester);
      await _restore(tester, fixture.item);
      expect(fixture.trash.items, isEmpty);
      fixture.expectRestored();
      expect(fixture.writeAttempts, 1);
    });

    testWidgets('${category.name}: corrupt snapshot never reaches storage', (
      tester,
    ) async {
      final fixture = _Fixture(category, payload: {'invalid': true});
      await _openTrash(tester, fixture);
      await _restore(tester, fixture.item);
      expect(fixture.trash.items.single, same(fixture.item));
      expect(fixture.writeAttempts, 0);
      expect(find.textContaining('恢复失败'), findsOneWidget);
    });

    testWidgets('${category.name}: storage failure retains the original snapshot', (
      tester,
    ) async {
      final fixture = _Fixture(category)..failSave();
      await _openTrash(tester, fixture);
      await _restore(tester, fixture.item);
      expect(fixture.trash.items.single, same(fixture.item));
      expect(fixture.writeAttempts, 1);
      expect(find.textContaining('恢复失败'), findsOneWidget);
    });

    testWidgets('${category.name}: conflicting live content is never overwritten', (
      tester,
    ) async {
      final fixture = _Fixture(category);
      fixture.seedConflict();
      await _openTrash(tester, fixture);
      await _restore(tester, fixture.item);
      expect(fixture.trash.items.single, same(fixture.item));
      expect(fixture.writeAttempts, 0);
      expect(find.text('恢复失败，请重试'), findsOneWidget);
    });
  }

  for (final category in TrashItemCategory.values) {
    testWidgets('${category.name}: mismatched original identity stays in trash', (
      tester,
    ) async {
      final base = _Fixture(category);
      final payload = category == TrashItemCategory.character
          ? {...base.item.payload, 'id': 'different-character'}
          : base.item.payload;
      final fixture = _Fixture(
        category,
        payload: payload,
        originalId: category == TrashItemCategory.character
            ? base.item.originalId
            : 'different-id',
      );
      await _openTrash(tester, fixture);
      await _restore(tester, fixture.item);
      expect(fixture.trash.items.single, same(fixture.item));
      expect(fixture.writeAttempts, 0);
    });
  }

  testWidgets('settings opens the wired trash route and Back returns to settings', (
    tester,
  ) async {
    final fixture = _Fixture(TrashItemCategory.session);
    final navigator = await _pumpHarness(tester, fixture);
    navigator.pushNamed(NyxRoutes.settings);
    await tester.pumpAndSettle();
    // 设置项位于惰性列表底部，滚动到回收站入口后再操作。
    final entry = find.byKey(const Key('settings-trash'));
    await tester.scrollUntilVisible(
      entry,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(TrashPage), findsOneWidget);
    expect(tester.widget<TrashPage>(find.byType(TrashPage)).onRestoreItem, isNotNull);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(TrashPage), findsNothing);
    expect(find.byKey(const Key('settings-trash')), findsOneWidget);
  });

  testWidgets('cleanup failure retries without writing the target twice', (
    tester,
  ) async {
    final fixture = _Fixture(TrashItemCategory.preset);
    fixture.trash.failCleanup = true;
    await _openTrash(tester, fixture);
    await _restore(tester, fixture.item);
    fixture.expectRestored();
    expect(fixture.trash.items.single, same(fixture.item));
    fixture.trash.failCleanup = false;
    await _restore(tester, fixture.item);
    expect(fixture.trash.items, isEmpty);
    expect(fixture.writeAttempts, 1);
  });

  testWidgets('unreadable sessions block restoration without overwriting storage', (
    tester,
  ) async {
    final fixture = _Fixture(TrashItemCategory.session);
    fixture.sessions.hasUnreadableRecords = true;
    await _openTrash(tester, fixture);
    await _restore(tester, fixture.item);
    expect(fixture.trash.items.single, same(fixture.item));
    expect(fixture.sessions.saveAttempts, 0);
  });

  testWidgets('created character restores its original identity', (tester) async {
    const id = '0123456789abcdef0123456789abcdef';
    final card = decodeCharacterDocument(
      utf8.encode(jsonEncode(_characterJson)), id: id,
    );
    final fixture = _Fixture(
      TrashItemCategory.character, originalId: id,
      payload: jsonDecode(utf8.decode(editCharacterDocument(card))) as Map<String, Object?>,
    );
    await _openTrash(tester, fixture);
    await _restore(tester, fixture.item);
    expect(fixture.trash.items, isEmpty);
    expect(fixture.characters.cards.keys, [id]);
    expect(fixture.characters.cards[id]!.name, card.name);
  });

  testWidgets('created card with unsupported extensions keeps its full snapshot', (
    tester,
  ) async {
    final fixture = _Fixture(
      TrashItemCategory.character,
      originalId: '0123456789abcdef0123456789abcdef',
      restorableCharacters: false,
    );
    await _openTrash(tester, fixture);
    await _restore(tester, fixture.item);
    expect(fixture.trash.items.single, same(fixture.item));
    expect(fixture.writeAttempts, 0);
  });

  for (final failCleanup in [false, true]) {
    testWidgets('local created card restores all fields and retries after ${failCleanup ? 'cleanup failure' : 'success'}', (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('nyx-created-trash-'),
      ))!;
      final localTrash = LocalTrashRepository(document: AtomicDocumentFile(
        fileName: LocalTrashRepository.documentFileName,
        maxBytes: LocalTrashRepository.maxBytes,
        documentsDirectory: () async => root,
      ));
      addTearDown(() async {
        await localTrash.close();
        await AtomicDocumentFile.drainWrites();
        await root.delete(recursive: true);
      });
      const id = '0123456789abcdef0123456789abcdef';
      final card = decodeCharacterDocument(utf8.encode(jsonEncode({
        'spec': 'chara_card_v3', 'spec_version': '3.0',
        'data': {
          'name': '本地新建角色', 'description': '完整描述', 'first_mes': '你好',
          'personality': '沉稳', 'scenario': '雨夜', 'tags': ['本地', '测试'],
          'mes_example': '<START>\n示例', 'system_prompt': '系统提示',
          'post_history_instructions': '末尾提示', 'alternate_greetings': ['另一开场'],
          'creator': '作者', 'creator_notes': '备注', 'character_version': '2.1',
          'extensions': {'depth_prompt': {'prompt': '深度提示', 'depth': 3, 'role': 'system'}},
        },
      })), id: id);
      final document = File.fromUri(root.uri.resolve('characters-v1/$id/card.json'));
      late List<int> deletedBytes;
      late _Fixture fixture;
      late LocalCharacterRepository characters;
      late TrashRepository trash;
      await tester.runAsync(() async {
        // 构造回收站后接入真实删除；不再手工植入恢复快照。
        fixture = _Fixture(TrashItemCategory.character);
        fixture.trash.items.clear();
        trash = failCleanup ? fixture.trash : localTrash;
        characters = LocalCharacterRepository(
          documentsDirectory: () async => root, trashRepository: trash,
        );
        await characters.saveCard(card);
        final payload = jsonDecode(await document.readAsString()) as Map<String, dynamic>;
        payload['data']['extensions']['custom'] = {'nested': [1, '完整保留']};
        payload['data']['extensions']['tavern_helper'] = {'variables': {'score': 42}};
        await document.writeAsString(jsonEncode(payload));
        final library = LibraryViewModel(repository: characters);
        await library.loadImported();
        expect(library.beginRemoval(library.visibleCharacters.singleWhere((c) => c.id == id)), isTrue);
        expect(await library.confirmRemoval(), isTrue);
        library.dispose();
        fixture.item = (await trash.list()).single;
        // 新建卡按完整文档信封保存，恢复时不再经过可编辑投影。
        expect(fixture.item.payload, {
          'format': 'nyx-character-trash',
          'version': 1,
          'characterId': id,
          'document': payload,
        });
        deletedBytes = await document.readAsBytes();
        expect(await characters.loadImported(), isEmpty);
      });
      fixture.trash.failCleanup = failCleanup;
      final navigator = await _pumpHarness(tester, fixture, characters: characters, trash: trash);
      navigator.pushNamed(NyxRoutes.trash);
      final button = find.byKey(Key('trash-restore-${fixture.item.id}'));
      await _pumpIoUntil(tester, () => button.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.ensureVisible(button);
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      await tester.tap(button);
      await _pumpIoUntil(tester, () => find.text(
        failCleanup ? '恢复失败，请重试' : '回收站为空',
      ).evaluate().isNotEmpty);
      await tester.runAsync(() async {
        final restored = (await characters.loadImported()).single;
        expect(restored.id, id);
        expect(sameEditableCharacter(restored, card), isTrue);
        expect(await document.readAsBytes(), deletedBytes);
        expect(await trash.list(), hasLength(failCleanup ? 1 : 0));
        if (!failCleanup) await localTrash.moveToTrash(fixture.item);
      });
      fixture.trash.failCleanup = false;
      navigator.pop();
      await tester.pumpAndSettle();
      navigator.pushNamed(NyxRoutes.trash);
      await _pumpIoUntil(tester, () => button.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.ensureVisible(button);
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      await tester.tap(button);
      await _pumpIoUntil(tester, () => find.text('回收站为空').evaluate().isNotEmpty);
      await tester.runAsync(() async {
        expect(await trash.list(), isEmpty);
        final restored = (await characters.loadImported()).single;
        expect(restored.id, id);
        expect(sameEditableCharacter(restored, card), isTrue);
        expect(await document.readAsBytes(), deletedBytes);
      });
      expect(tester.takeException(), isNull);
    });
  }

  for (final category in TrashItemCategory.values) {
    testWidgets('${category.name}: real ViewModel deletion round trips through TrashPage', (
      tester,
    ) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('nyx-trash-wiring-'),
      ))!;
      final fixture = _Fixture(category);
      final trash = LocalTrashRepository(document: AtomicDocumentFile(
        fileName: LocalTrashRepository.documentFileName,
        maxBytes: LocalTrashRepository.maxBytes,
        documentsDirectory: () async => root,
      ));
      addTearDown(() async {
        await trash.close();
        await AtomicDocumentFile.drainWrites();
        await LocalResourceCatalogRepository.drainWrites();
        await LocalChatSessionRepository.drainWrites();
        await root.delete(recursive: true);
      });
      final characters = LocalCharacterRepository(documentsDirectory: () async => root, trashRepository: trash);
      final sessions = LocalChatSessionRepository(documentsDirectory: () async => root, trashRepository: trash);
      final resources = LocalResourceCatalogRepository(directoryProvider: () async => root, trashRepository: trash);
      late Map<String, Object?> expectedPayload;
      late List<int> deletedCharacterBytes;
      await tester.runAsync(() async {
        switch (category) {
          case TrashItemCategory.character:
            final draft = decodeCharacterFile(utf8.encode(jsonEncode(_characterJson)));
            await characters.saveImport(draft);
            final library = LibraryViewModel(repository: characters);
            await library.loadImported();
            expect(library.beginRemoval(draft.card), isTrue);
            expect(await library.confirmRemoval(), isTrue);
            library.dispose();
            // 删除时保存完整文档信封，恢复时按原 ID 无损写回。
            expectedPayload = {
              'format': 'nyx-character-trash',
              'version': 1,
              'characterId': draft.card.id,
              'document': _characterJson,
            };
            expect(await characters.loadImported(), isEmpty);
            deletedCharacterBytes = await File.fromUri(root.uri.resolve('characters-v1/${draft.card.id}/card.json')).readAsBytes();
          case TrashItemCategory.session:
            await sessions.save(_session());
            final generation = MemoryChatGenerationRepository();
            final chat = ChatViewModel(connections: MemoryModelConnectionRepository(), generation: generation, sessions: sessions);
            await chat.ready;
            final session = chat.sessions.single;
            // 待保存草稿也必须进入快照，不退回上次落盘版本。
            session.draft = '删除前未保存草稿';
            session.changed(DateTime.now().toUtc());
            expectedPayload = ChatSessionMapper.encode(session.snapshot());
            expect(await chat.deleteSession(session.id), isTrue);
            expect(chat.sessions, isEmpty);
            chat.dispose();
            await generation.dispose();
            expect((await sessions.loadAll()).sessions, isEmpty);
          case TrashItemCategory.worldbook:
          case TrashItemCategory.regex:
          case TrashItemCategory.preset:
            final kind = fixture.resource!.kind;
            final catalog = await resources.create(fixture.resource!.withRevision(0));
            final stored = catalog.resources(kind).single;
            expectedPayload = _resourceJson(stored);
            final workshop = WorkshopResourcesViewModel(repository: resources, kind: kind);
            await workshop.load();
            expect(await workshop.delete(stored), isTrue);
            workshop.dispose();
            expect((await resources.load()).resources(kind), isEmpty);
        }
        fixture.item = (await trash.list()).single;
        expect(fixture.item.category, category);
        expect(fixture.item.payload, expectedPayload);
        expect(fixture.item.isExpired(now: fixture.item.deletedAt.add(const Duration(days: 30)).subtract(const Duration(microseconds: 1))), isFalse);
        expect(fixture.item.isExpired(now: fixture.item.deletedAt.add(const Duration(days: 30))), isTrue);
      });
      final navigator = await _pumpHarness(
        tester, fixture, trash: trash, characters: characters,
        sessions: sessions, resources: resources,
      );
      navigator.pushNamed(NyxRoutes.trash);
      final button = find.byKey(Key('trash-restore-${fixture.item.id}'));
      await _pumpIoUntil(tester, () => button.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      await tester.tap(button);
      await _pumpIoUntil(
        tester, () => find.text('回收站为空').evaluate().isNotEmpty,
      );
      await tester.runAsync(() async {
        expect(await trash.list(), isEmpty);
        switch (category) {
          case TrashItemCategory.character:
            final restored = (await characters.loadImported()).single;
            expect(restored.id, fixture.item.originalId);
            expect(sameEditableCharacter(restored, _character), isTrue);
            expect(await File.fromUri(root.uri.resolve('characters-v1/${restored.id}/card.json')).readAsBytes(), deletedCharacterBytes);
          case TrashItemCategory.session:
            expect(ChatSessionMapper.encode((await sessions.loadAll()).sessions.single), expectedPayload);
          case TrashItemCategory.worldbook:
          case TrashItemCategory.regex:
          case TrashItemCategory.preset:
            final restored = (await resources.load()).resources(fixture.resource!.kind).single;
            expect(restored.id, fixture.item.originalId);
            expect(restored.name, fixture.resource!.name);
            expect(_resourceJson(restored.withRevision(0)), _resourceJson(fixture.resource!.withRevision(0)));
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('回收站为空'), findsOneWidget);
    });
  }
}

final _characterJson = <String, Object?>{
  'spec': 'chara_card_v2', 'spec_version': '2.0',
  'data': {
    'name': '恢复角色', 'description': '角色设定', 'first_mes': '你好',
    'personality': '', 'scenario': '', 'extensions': {'custom': 'preserved'},
  },
};
final _character = decodeCharacterFile(utf8.encode(jsonEncode(_characterJson))).card;

ChatSessionSnapshot _session({String draft = '草稿'}) => ChatSessionSnapshot(
  id: 'session-trash-restore', character: _character, opening: '你好',
  createdAt: DateTime.utc(2026, 11, 1), updatedAt: DateTime.utc(2026, 11, 2),
  revision: 5, turns: const [ChatTurn(id: 'turn-trash-test', userText: '用户问题', assistantText: '已保存回答', status: ChatTurnStatus.complete)], draft: draft,
);

CatalogResource _resource(TrashItemCategory category, {String name = '恢复资源'}) =>
    switch (category) {
      TrashItemCategory.worldbook => Worldbook(
        id: 'restore-worldbook', name: name, revision: 7, entries: [WorldbookEntry(id: 'entry', name: '完整词条', keys: const ['关键词'], content: '世界书正文', sticky: 3, cooldown: 2)],
      ),
      TrashItemCategory.regex => RegexRule(
        id: 'restore-regex', name: name, revision: 7,
        pattern: 'hello', replacement: '你好',
      ),
      TrashItemCategory.preset => Preset(
        id: 'restore-preset', name: name, revision: 7,
        prompts: const [PresetPrompt(id: 'history', name: '历史', slot: PresetSlot.history)],
      ),
      _ => throw StateError('Not a resource category'),
    };

Map<String, Object?> _resourceJson(CatalogResource value) => switch (value) {
  Worldbook() => WorldbookMapper.encode(value),
  Preset() => PresetMapper.encode(value),
  RegexRule() => RegexRuleMapper.encode(value),
  QuickPhrase() => throw StateError('No trash category'),
};

final class _Fixture {
  _Fixture(
    this.category, {
    Map<String, Object?>? payload,
    String? originalId,
    bool restorableCharacters = true,
  }) : characters = restorableCharacters
           ? MemoryRestorableCharacterRepository()
           : MemoryCharacterRepository() {
    resource = switch (category) {
      TrashItemCategory.session || TrashItemCategory.character => null,
      _ => _resource(category),
    };
    final raw = switch (category) {
      TrashItemCategory.character => _characterJson,
      TrashItemCategory.session => ChatSessionMapper.encode(_session()),
      TrashItemCategory.worldbook => WorldbookMapper.encode(resource! as Worldbook),
      TrashItemCategory.regex => RegexRuleMapper.encode(resource! as RegexRule),
      TrashItemCategory.preset => PresetMapper.encode(resource! as Preset),
    };
    item = TrashItem(
      id: 'trash-${category.name}', category: category,
      originalId: originalId ?? resource?.id ??
          (category == TrashItemCategory.character ? _character.id : _session().id),
      title: '待恢复条目', deletedAt: DateTime.now(), payload: payload ?? raw,
    );
    trash.items.add(item);
  }

  final TrashItemCategory category;
  late TrashItem item;
  late final CatalogResource? resource;
  final trash = _TrashRepository();
  final MemoryCharacterRepository characters;
  final sessions = MemoryChatSessionRepository();
  final resources = MemoryResourceCatalogRepository();

  int get writeAttempts => characters.saveAttempts + sessions.saveAttempts + resources.saves;

  void failSave() {
    characters.failSave = true;
    sessions.failSave = true;
    resources.saveFailure = ResourceCatalogIssue.save;
  }

  void seedConflict() {
    switch (category) {
      case TrashItemCategory.character:
        characters.cards[_character.id] = decodeCharacterDocument(
          utf8.encode(jsonEncode({..._characterJson, 'data': {
            'name': '现有角色', 'description': '', 'first_mes': '',
          }})), id: _character.id,
        );
      case TrashItemCategory.session:
        sessions.records[_session().id] = _session(draft: '现有草稿');
      case TrashItemCategory.worldbook:
      case TrashItemCategory.regex:
      case TrashItemCategory.preset:
        final other = _resource(category, name: '现有资源');
        resources.catalog = ResourceCatalogSnapshot(
          revision: 7,
          presets: other is Preset ? [other] : [],
          worldbooks: other is Worldbook ? [other] : [],
          regexRules: other is RegexRule ? [other] : [],
        );
    }
  }

  void expectRestored() {
    switch (category) {
      case TrashItemCategory.character:
        expect(characters.cards.keys, [item.originalId]);
        expect(characters.cards[item.originalId]!.name, _character.name);
      case TrashItemCategory.session:
        expect(sessions.records.keys, [item.originalId]);
        expect(sessions.records[item.originalId]!.draft, '草稿');
      case TrashItemCategory.worldbook:
      case TrashItemCategory.regex:
      case TrashItemCategory.preset:
        final restored = resources.catalog.resources(resource!.kind).single;
        expect(restored.id, item.originalId);
        expect(restored.name, resource!.name);
        expect(resources.catalog.defaultPresetId, isNull);
    }
  }
}

final class _TrashRepository implements RecoverableTrashRepository {
  final items = <TrashItem>[];
  bool failCleanup = false;

  @override
  Future<bool> restore(String id, Future<bool> Function(TrashItem) restoreItem) async {
    final item = items.where((item) => item.id == id).firstOrNull;
    if (item == null || !await restoreItem(item)) return false;
    if (failCleanup) throw const FormatException('cleanup failed');
    items.remove(item);
    return true;
  }

  @override
  Future<List<TrashItem>> list({TrashItemCategory? category}) async =>
      items.where((item) => category == null || item.category == category).toList();
  @override
  Future<int> cleanExpired({DateTime? now}) async => 0;
  @override
  Future<TrashItem> moveToTrash(TrashItem item) async { items.add(item); return item; }
  @override
  Future<bool> permanentlyDelete(String id) async {
    final before = items.length;
    items.removeWhere((item) => item.id == id);
    return before != items.length;
  }
  @override
  Future<TrashItem?> takeForRestore(String id) => throw StateError('Use durable restore');
}

Future<NavigatorState> _pumpHarness(
  WidgetTester tester, _Fixture fixture, {
  TrashRepository? trash,
  CharacterRepository? characters,
  ChatSessionRepository? sessions,
  ResourceCatalogRepository? resources,
}) async {
  final appearance = NyxAppearanceController();
  addTearDown(appearance.dispose);
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(MaterialApp(
    navigatorKey: navigator,
    home: const Scaffold(body: Text('home')),
    routes: NyxRoutes.builders(
      appearance: appearance, onImport: () {}, onImportCharacter: () async => null,
      onSelectCharacter: (_) {}, trashRepository: trash ?? fixture.trash,
      characterRepository: characters ?? fixture.characters,
      chatSessionRepository: sessions ?? fixture.sessions,
      resourceRepository: resources ?? fixture.resources,
      personaRepository: MemoryPersonaRepository(),
      pluginPackageRepository: MemoryPluginPackageRepository(),
      modelConnectionRepository: MemoryModelConnectionRepository(),
    ),
  ));
  await tester.pumpAndSettle();
  return navigator.currentState!;
}

Future<void> _openTrash(WidgetTester tester, _Fixture fixture) async {
  final navigator = await _pumpHarness(tester, fixture);
  navigator.pushNamed(NyxRoutes.trash);
  await tester.pumpAndSettle();
  expect(find.byType(TrashPage), findsOneWidget);
}

Future<void> _reopenTrash(WidgetTester tester) async {
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  navigator.pop();
  await tester.pumpAndSettle();
  navigator.pushNamed(NyxRoutes.trash);
  await tester.pumpAndSettle();
}

Future<void> _restore(WidgetTester tester, TrashItem item) async {
  final button = find.byKey(Key('trash-restore-${item.id}'));
  expect(tester.widget<IconButton>(button).onPressed, isNotNull);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _pumpIoUntil(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 300; attempt++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (ready()) return;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  }
  expect(ready(), isTrue, reason: 'Local repository operation did not finish');
}
