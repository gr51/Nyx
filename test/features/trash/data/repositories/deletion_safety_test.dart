// 验证真实删除的快照先行、失败保留、冲突保护、可选接线和并发恢复无死锁。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/trash/data/repositories/local_trash_repository.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../support/trash_test_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late TrashTestStore trashStore;
  late LocalTrashRepository trash;
  late LocalChatSessionRepository sessions;
  late LocalCharacterRepository characters;
  late LocalResourceCatalogRepository resources;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-delete-safety-');
    trashStore = TrashTestStore(now: DateTime.now);
    trash = LocalTrashRepository(
      store: trashStore,
      document: AtomicDocumentFile(
        fileName: LocalTrashRepository.documentFileName,
        maxBytes: LocalTrashRepository.maxBytes,
        documentsDirectory: () async => root,
      ),
    );
    sessions = LocalChatSessionRepository(documentsDirectory: () async => root, trashRepository: trash);
    characters = LocalCharacterRepository(documentsDirectory: () async => root, trashRepository: trash);
    resources = LocalResourceCatalogRepository(directoryProvider: () async => root, trashRepository: trash);
  });
  tearDown(() async {
    await LocalChatSessionRepository.drainWrites();
    await LocalResourceCatalogRepository.drainWrites();
    await AtomicDocumentFile.drainWrites();
    await trash.close();
    await trashStore.close();
    await root.delete(recursive: true);
  });

  for (final category in TrashItemCategory.values) {
    test('${category.name}: failed trash write leaves original bytes untouched', () async {
      final session = storageSnapshot();
      final draft = decodeCharacterFile(utf8.encode(jsonEncode({
        'name': '保留角色', 'description': '原文', 'first_mes': '你好',
        'extensions': {'custom': [1, '完整扩展']},
      })));
      CatalogResource? stored;
      switch (category) {
        case TrashItemCategory.session:
          await sessions.save(session);
        case TrashItemCategory.character:
          await characters.saveImport(draft);
        case TrashItemCategory.worldbook:
        case TrashItemCategory.preset:
        case TrashItemCategory.regex:
          final resource = _resource(category);
          stored = (await resources.create(resource)).resources(resource.kind).single;
      }
      final before = await _files(root);
      // 回收站写入失败必须阻止删除，且不改动原资源文件。
      trashStore.failBatchWrites = true;
      final Future<void> deletion = switch (category) {
        TrashItemCategory.session => sessions.delete(session, savedRevision: session.revision),
        TrashItemCategory.character => characters.deleteImported(draft.card.id),
        _ => resources.delete(stored!).then<void>((_) {}),
      };
      await expectLater(deletion, throwsA(isA<Exception>()));
      expect(await _files(root), before);
    });
  }

  test('stale session and resource revisions never create trash entries', () async {
    final snapshot = storageSnapshot(revision: 2);
    await sessions.save(snapshot);
    await expectLater(sessions.delete(snapshot, savedRevision: 1), throwsA(isA<Exception>()));
    final book = _resource(TrashItemCategory.worldbook);
    final stored = (await resources.create(book)).worldbooks.single;
    await resources.update(stored);
    await expectLater(resources.delete(stored), throwsA(isA<ResourceCatalogException>()));
    expect(await trash.list(), isEmpty);
    expect((await sessions.loadAll()).sessions, hasLength(1));
    expect((await resources.load()).worldbooks, hasLength(1));
  });

  test('workshop captures persisted resource instead of same-revision caller projection', () async {
    final stored = (await resources.create(_resource(TrashItemCategory.worldbook))).worldbooks.single;
    await resources.delete(stored.copyWith(name: '未保存的草稿', entries: []));
    expect((await trash.list()).single.payload, WorldbookMapper.encode(stored));
  });

  test('quick phrases remain permanent and no-trash callers retain deletion support', () async {
    final phrase = (await resources.create(const QuickPhrase(id: 'phrase', name: '快捷短语', actionName: '发送', text: '正文'))).quickPhrases.single;
    await resources.delete(phrase);
    final plainResources = LocalResourceCatalogRepository(directoryProvider: () async => root);
    final book = (await plainResources.create(_resource(TrashItemCategory.worldbook))).worldbooks.single;
    await plainResources.delete(book);
    final plainSessions = LocalChatSessionRepository(documentsDirectory: () async => root);
    final session = storageSnapshot();
    await plainSessions.save(session);
    await plainSessions.delete(session, savedRevision: session.revision);
    final plainCharacters = LocalCharacterRepository(documentsDirectory: () async => root);
    final draft = decodeCharacterFile(utf8.encode('{"name":"可删除","description":"","first_mes":""}'));
    await plainCharacters.saveImport(draft);
    await plainCharacters.deleteImported(draft.card.id);
    expect((await sessions.loadAll()).sessions, isEmpty);
    expect(await characters.loadImported(), isEmpty);
    expect((await resources.load()).worldbooks, isEmpty);
    expect((await resources.load()).quickPhrases, isEmpty);
    expect(await trash.list(), isEmpty);
  });

  test('unsaved session is recoverable with full draft and bounded Unicode title', () async {
    final session = ChatSession(storageCharacter(), id: 'session-unsaved', now: DateTime.now().toUtc());
    session.draft = '未落盘内容';
    final snapshot = session.snapshot();
    await sessions.delete(snapshot, savedRevision: 0);
    final item = (await trash.list()).single;
    expect(item.payload, ChatSessionMapper.encode(snapshot));
    final longTitle = TrashItem.forDeletion(category: TrashItemCategory.session,
      originalId: snapshot.id, title: '${'字' * 511}😀剩余标题', payload: item.payload);
    expect(longTitle.title, '字' * 511);
    expect(longTitle.id, isNot(item.id));
  });

  test('restore releases trash lock while waiting for real deletion and keeps new snapshots', () async {
    final stored = (await resources.create(_resource(TrashItemCategory.worldbook))).worldbooks.single;
    // 恢复旧条目进入目标仓储前暂停；删除占用目标锁并写回收站。
    final old = TrashItem.forDeletion(category: TrashItemCategory.worldbook,
      originalId: 'old-book', title: '旧条目', payload: WorldbookMapper.encode(stored));
    await trash.moveToTrash(old);
    final entered = Completer<void>();
    final release = Completer<void>();
    final restore = trash.restore(old.id, (_) async {
      entered.complete();
      await release.future;
      await resources.load();
      return true;
    });
    await entered.future;
    try {
      await resources.delete(stored).timeout(const Duration(seconds: 5));
    } finally {
      release.complete();
    }
    expect(await restore.timeout(const Duration(seconds: 5)), isTrue);
    expect((await trash.list()).single.originalId, stored.id);
  });

  test('session load waits until trash-backed deletion finishes', () async {
    final gate = _GateTrash(trash);
    final deleting = LocalChatSessionRepository(documentsDirectory: () async => root, trashRepository: gate);
    final snapshot = storageSnapshot();
    await deleting.save(snapshot);
    final deletion = deleting.delete(snapshot, savedRevision: snapshot.revision);
    await gate.entered.future;
    var loaded = false;
    final loading = sessions.loadAll().then((value) { loaded = true; return value; });
    try {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(loaded, isFalse);
    } finally {
      gate.release.complete();
    }
    await deletion;
    expect((await loading).sessions, isEmpty);
    expect((await trash.list()).single.payload, ChatSessionMapper.encode(snapshot));
  });
}

CatalogResource _resource(TrashItemCategory category) => switch (category) {
  TrashItemCategory.worldbook => Worldbook(id: 'book', name: '世界书', entries: const []),
  TrashItemCategory.preset => Preset(id: 'preset', name: '预设', prompts: const [PresetPrompt(id: 'history', name: '历史', slot: PresetSlot.history)]),
  TrashItemCategory.regex => RegexRule(id: 'regex', name: '正则', pattern: 'a', replacement: 'b'),
  _ => throw StateError('Not a resource'),
};

Future<Map<String, List<int>>> _files(Directory root) async => {
  await for (final file in root.list(recursive: true))
    if (file is File) file.path.substring(root.path.length + 1): await file.readAsBytes(),
};

final class _GateTrash implements TrashRepository {
  _GateTrash(this.delegate);
  final TrashRepository delegate;
  final entered = Completer<void>();
  final release = Completer<void>();
  @override
  Future<TrashItem> moveToTrash(TrashItem item) async {
    final saved = await delegate.moveToTrash(item);
    entered.complete();
    await release.future;
    return saved;
  }
  @override
  Future<List<TrashItem>> list({TrashItemCategory? category}) => delegate.list(category: category);
  @override
  Future<int> cleanExpired({DateTime? now}) => delegate.cleanExpired(now: now);
  @override
  Future<bool> permanentlyDelete(String id) => delegate.permanentlyDelete(id);
  @override
  Future<TrashItem?> takeForRestore(String id) => delegate.takeForRestore(id);
}
