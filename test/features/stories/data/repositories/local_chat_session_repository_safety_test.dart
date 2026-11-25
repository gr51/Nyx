// 验证存储失败不破坏已提交会话，并限制符号链接、任意路径和隐私字段。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/data/services/chat_session_file_store.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';

import '../../../../support/chat_session_storage_fixture.dart';

Matcher _failure(ChatSessionFailureKind kind) => throwsA(
  isA<ChatSessionFailure>().having((error) => error.kind, 'kind', kind),
);

void main() {
  late Directory documents;
  late Directory root;
  late LocalChatSessionRepository repository;
  File mainFile() => File.fromUri(root.uri.resolve('session-synthetic-1.json'));

  setUp(() async {
    documents = await Directory.systemTemp.createTemp('nyx-chat-safety-');
    root = Directory.fromUri(documents.uri.resolve('chat-sessions-v1/'));
    repository = LocalChatSessionRepository(
      documentsDirectory: () async => documents,
    );
  });

  tearDown(() async {
    if (await documents.exists()) await documents.delete(recursive: true);
  });

  for (final malformed in [
    '{broken',
    jsonEncode({...ChatSessionMapper.encode(storageSnapshot()), 'version': 99}),
    jsonEncode(
      ChatSessionMapper.encode(storageSnapshot(id: 'session-foreign')),
    ),
    jsonEncode({
      ...ChatSessionMapper.encode(storageSnapshot()),
      'apiKey': 'synthetic-key',
    }),
  ]) {
    test(
      'save never overwrites malformed, foreign or unsupported main ${malformed.length}',
      () async {
        await root.create();
        await mainFile().writeAsString(malformed);
        final result = await repository.loadAll();
        expect(result.sessions, isEmpty);
        expect(result.hasUnreadableRecords, isTrue);
        await expectLater(
          repository.save(storageSnapshot(revision: 2)),
          _failure(ChatSessionFailureKind.invalidRecord),
        );
        expect(await mainFile().readAsString(), malformed);
        expect(
          await root.list().toList(),
          hasLength(1),
          reason: 'No staging for an invalid main',
        );
      },
    );
  }

  test('delete rejects another writer’s newer committed revision', () async {
    final old = storageSnapshot();
    await repository.save(old);
    await repository.save(storageSnapshot(revision: 2));
    await expectLater(repository.delete(old, savedRevision: 1),
        _failure(ChatSessionFailureKind.invalidRecord));
    expect(await mainFile().exists(), isTrue);
    await repository.delete(storageSnapshot(revision: 2), savedRevision: 2);
    expect(await mainFile().exists(), isFalse);
  });

  test('directory at a committed file is warned and never replaced', () async {
    await Directory(mainFile().path).create(recursive: true);
    final result = await repository.loadAll();
    expect(result.sessions, isEmpty);
    expect(result.hasUnreadableRecords, isTrue);
    await expectLater(
      repository.save(storageSnapshot()),
      _failure(ChatSessionFailureKind.invalidRecord),
    );
    expect(await Directory(mainFile().path).exists(), isTrue);
  });

  test(
    'publish failure preserves previous bytes and complete uncommitted file',
    () async {
      await repository.save(storageSnapshot());
      final before = await mainFile().readAsBytes();
      final store = _FailOncePublicationStore();
      final failing = LocalChatSessionRepository(
        documentsDirectory: () async => documents,
        fileStore: store,
      );
      await expectLater(
        failing.save(storageSnapshot(revision: 2)),
        _failure(ChatSessionFailureKind.save),
      );
      expect(await mainFile().readAsBytes(), orderedEquals(before));
      final pending = (await root.list().toList())
          .whereType<File>()
          .singleWhere((file) => file.path.endsWith('.tmp'));
      expect(
        ChatSessionMapper.decode(
          await pending.readAsBytes(),
          fileId: 'session-synthetic-1',
        ).revision,
        2,
      );
      final loaded = await repository.loadAll();
      expect(loaded.sessions.single.revision, 1);
      expect(loaded.hasUnreadableRecords, isFalse);
      // A failed write does not poison the per-session queue.
      await failing.save(storageSnapshot(revision: 3));
      expect((await repository.loadAll()).sessions.single.revision, 3);
      expect(
        await pending.exists(),
        isTrue,
        reason: 'Failed pending data is never auto-cleaned',
      );
    },
  );

  test(
    'partial write failure preserves old main and partial pending data',
    () async {
      await repository.save(storageSnapshot());
      final before = await mainFile().readAsBytes();
      final failing = LocalChatSessionRepository(
        documentsDirectory: () async => documents,
        fileStore: _PartialWriteStore(),
      );
      await expectLater(
        failing.save(storageSnapshot(revision: 2)),
        _failure(ChatSessionFailureKind.save),
      );
      expect(await mainFile().readAsBytes(), orderedEquals(before));
      expect(
        await File.fromUri(root.uri.resolve('.pending-partial.tmp'))
            .readAsString(),
        'partial',
      );
      expect((await repository.loadAll()).sessions.single.revision, 1);
    },
  );

  test('failed first publish is not claimed as saved history', () async {
    final failing = LocalChatSessionRepository(
      documentsDirectory: () async => documents,
      fileStore: _FailOncePublicationStore(),
    );
    await expectLater(
      failing.save(storageSnapshot()),
      _failure(ChatSessionFailureKind.save),
    );
    final loaded = await repository.loadAll();
    expect(loaded.sessions, isEmpty);
    expect(loaded.hasUnreadableRecords, isFalse);
    expect(
      await root.list().toList(),
      hasLength(1),
      reason: 'Only uncommitted data remains',
    );
  });

  test(
    'main is revalidated after staging rather than overwriting new corruption',
    () async {
      await repository.save(storageSnapshot());
      final store = _AfterStagingStore(() async {
        await mainFile().writeAsString('newly corrupt');
      });
      final racing = LocalChatSessionRepository(
        documentsDirectory: () async => documents,
        fileStore: store,
      );
      await expectLater(
        racing.save(storageSnapshot(revision: 2)),
        _failure(ChatSessionFailureKind.invalidRecord),
      );
      expect(await mainFile().readAsString(), 'newly corrupt');
      expect(store.published, isFalse);
      expect(
        await root.list().toList(),
        hasLength(2),
        reason: 'Corrupt main and pending data both kept',
      );
    },
  );

  test('snapshot is captured before waiting for documents', () async {
    final ready = Completer<Directory>();
    final tags = ['captured'];
    final snapshot = storageSnapshot(character: storageCharacter(tags: tags));
    final delayed = LocalChatSessionRepository(
      documentsDirectory: () => ready.future,
    );
    final save = delayed.save(snapshot);
    tags.add('late mutation');
    ready.complete(documents);
    await save;
    expect((await repository.loadAll()).sessions.single.character.tags, [
      'captured',
    ]);
  });

  test('only safe imported ID reconstructs a local portrait, other data stays untouched', () async {
    final importedId = 'import-${'a' * 64}';
    final imported = await Directory.fromUri(
      documents.uri.resolve('characters-v1/$importedId/'),
    ).create(recursive: true);
    final portrait = File.fromUri(imported.uri.resolve('portrait.png'));
    await portrait.writeAsBytes([137, 80, 78, 71]);
    final card = File.fromUri(imported.uri.resolve('card.json'));
    await card.writeAsString(
      '{"name":"different original","apiKey":"synthetic-private"}',
    );
    final appState = await Directory.fromUri(
      documents.uri.resolve('app-state-v1/'),
    ).create();
    final marker = File.fromUri(appState.uri.resolve('onboarding-completed'));
    await marker.writeAsString('synthetic-marker');
    final credential = File.fromUri(
      documents.uri.resolve('synthetic-secure-settings'),
    );
    await credential.writeAsString('synthetic-secret');

    await repository.save(
      storageSnapshot(
        character: storageCharacter(
          id: importedId,
          portraitPath: 'https://synthetic.invalid/should-never-fetch',
        ),
      ),
    );
    final json = await mainFile().readAsString();
    for (final token in [
      'portraitPath',
      'should-never-fetch',
      'apiKey',
      'synthetic-private',
      'synthetic-secret',
      'synthetic-marker',
      'authorization',
      'connection',
    ]) {
      expect(json, isNot(contains(token)));
    }
    final loaded = (await repository.loadAll()).sessions.single;
    expect(loaded.character.portraitPath, portrait.path);
    expect(
      loaded.character.name,
      '合成角色',
      reason: 'Character snapshot is not replaced by current card',
    );
    expect(loaded.character.openingMessage, '你好，我是 {{char}}。');
    expect(
      await card.readAsString(),
      '{"name":"different original","apiKey":"synthetic-private"}',
    );
    expect(await marker.readAsString(), 'synthetic-marker');
    expect(await credential.readAsString(), 'synthetic-secret');
    expect(await portrait.readAsBytes(), [137, 80, 78, 71]);
  });

  test('unsafe or missing character IDs never become portrait paths', () async {
    final ids = [
      '../outside',
      'import-../outside',
      'import-${'a' * 63}',
      'import-${'A' * 64}',
      'import-${'a' * 64}\n',
      'https://synthetic.invalid/image',
      'import-${'b' * 64}',
      'built-in-character',
    ];
    for (var index = 0; index < ids.length; index++) {
      await repository.save(
        storageSnapshot(
          id: 'session-character-$index',
          character: storageCharacter(
            id: ids[index],
            portraitPath: 'arbitrary-private-path',
          ),
        ),
      );
    }
    final loaded = await repository.loadAll();
    expect(loaded.sessions, hasLength(ids.length));
    for (final snapshot in loaded.sessions) {
      expect(snapshot.character.portraitPath, isNull);
    }
  });

  test('symlink session file is never followed or overwritten', () async {
    final outside = await Directory.systemTemp.createTemp('nyx-chat-outside-');
    addTearDown(() => outside.delete(recursive: true));
    final target = File.fromUri(outside.uri.resolve('private.json'));
    await target.writeAsBytes(ChatSessionMapper.encodeBytes(storageSnapshot()));
    final before = await target.readAsBytes();
    await root.create();
    if (!await _link(mainFile().path, target.path)) return;
    final loaded = await repository.loadAll();
    expect(loaded.sessions, isEmpty);
    expect(loaded.hasUnreadableRecords, isTrue);
    await expectLater(
      repository.save(storageSnapshot(revision: 2)),
      _failure(ChatSessionFailureKind.invalidRecord),
    );
    expect(await target.readAsBytes(), orderedEquals(before));
    expect(
      await FileSystemEntity.type(mainFile().path, followLinks: false),
      FileSystemEntityType.link,
    );
  });

  test('symlink sessions root gives explicit load/save failure', () async {
    final outside = await Directory.systemTemp.createTemp('nyx-chat-outside-');
    addTearDown(() => outside.delete(recursive: true));
    final target = File.fromUri(outside.uri.resolve('private'));
    await target.writeAsString('private sentinel');
    if (!await _link(root.path, outside.path)) return;
    await expectLater(
      repository.loadAll(),
      _failure(ChatSessionFailureKind.load),
    );
    await expectLater(
      repository.save(storageSnapshot()),
      _failure(ChatSessionFailureKind.save),
    );
    expect(await outside.list().toList(), hasLength(1));
    expect(await target.readAsString(), 'private sentinel');
  });

  for (final linkedComponent in ['characters-v1', 'import', 'portrait']) {
    test(
      'symlink $linkedComponent is not trusted for portrait reconstruction',
      () async {
        final importedId = 'import-${'a' * 64}';
        final outside = await Directory.systemTemp.createTemp(
          'nyx-chat-portrait-',
        );
        addTearDown(() => outside.delete(recursive: true));
        final characters = Directory.fromUri(
          documents.uri.resolve('characters-v1/'),
        );
        final imported = Directory.fromUri(
          characters.uri.resolve('$importedId/'),
        );
        final portrait = File.fromUri(imported.uri.resolve('portrait.png'));
        switch (linkedComponent) {
          case 'characters-v1':
            final target = await Directory.fromUri(
              outside.uri.resolve('$importedId/'),
            ).create();
            await File.fromUri(target.uri.resolve('portrait.png'))
                .writeAsBytes([1]);
            if (!await _link(characters.path, outside.path)) return;
          case 'import':
            await characters.create();
            await File.fromUri(outside.uri.resolve('portrait.png'))
                .writeAsBytes([1]);
            if (!await _link(imported.path, outside.path)) return;
          case 'portrait':
            await imported.create(recursive: true);
            final target = File.fromUri(outside.uri.resolve('portrait.png'));
            await target.writeAsBytes([1]);
            if (!await _link(portrait.path, target.path)) return;
        }
        await repository.save(
          storageSnapshot(character: storageCharacter(id: importedId)),
        );
        expect(
          (await repository.loadAll()).sessions.single.character.portraitPath,
          isNull,
        );
      },
    );
  }
}

Future<bool> _link(String path, String target) async {
  try {
    await Link(path).create(target);
    return true;
  } on FileSystemException catch (error) {
    markTestSkipped(
      'Symbolic links unavailable (OS code ${error.osError?.errorCode})',
    );
    return false;
  }
}

final class _FailOncePublicationStore extends ChatSessionFileStore {
  bool fail = true;

  @override
  Future<void> publish(File pending, File destination) async {
    if (fail) {
      fail = false;
      throw const FileSystemException(
        'synthetic publish failure with private path',
      );
    }
    await super.publish(pending, destination);
  }
}

final class _PartialWriteStore extends ChatSessionFileStore {
  @override
  Future<File> stage(Directory root, String id, List<int> bytes) async {
    await File.fromUri(root.uri.resolve('.pending-partial.tmp'))
        .writeAsString('partial');
    throw const FileSystemException('synthetic write failure');
  }
}

final class _AfterStagingStore extends ChatSessionFileStore {
  _AfterStagingStore(this.mutate);
  final Future<void> Function() mutate;
  bool published = false;

  @override
  Future<File> stage(Directory root, String id, List<int> bytes) async {
    final pending = await super.stage(root, id, bytes);
    await mutate();
    return pending;
  }

  @override
  Future<void> publish(File pending, File destination) async {
    published = true;
    await super.publish(pending, destination);
  }
}
