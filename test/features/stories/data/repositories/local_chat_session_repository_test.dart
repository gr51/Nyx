// 用临时目录和合成文档验证历史读回、更新发布、修订顺序及中断恢复。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/data/services/chat_session_file_store.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';

import '../../../../support/chat_session_storage_fixture.dart';

Matcher _failure(ChatSessionFailureKind kind) => throwsA(
  isA<ChatSessionFailure>().having((error) => error.kind, 'kind', kind),
);

void main() {
  late Directory documents;
  late Directory root;
  late LocalChatSessionRepository repository;

  File mainFile([String id = 'session-synthetic-1']) =>
      File.fromUri(root.uri.resolve('$id.json'));

  Future<void> fixture(ChatSessionSnapshot snapshot) async {
    await root.create(recursive: true);
    await mainFile(snapshot.id)
        .writeAsBytes(ChatSessionMapper.encodeBytes(snapshot));
  }

  setUp(() async {
    documents = await Directory.systemTemp.createTemp('nyx-chat-storage-');
    root = Directory.fromUri(documents.uri.resolve('chat-sessions-v1/'));
    repository = LocalChatSessionRepository(
      documentsDirectory: () async => documents,
    );
  });

  tearDown(() async {
    if (await documents.exists()) {
      await documents.delete(recursive: true);
    }
  });

  test(
    'missing history is empty and reads do not create directories',
    () async {
      final result = await repository.loadAll();
      expect(result.sessions, isEmpty);
      expect(result.hasUnreadableRecords, isFalse);
      expect(await documents.list().toList(), isEmpty);
    },
  );

  test('missing or unavailable documents is explicit failure', () async {
    final unavailable = LocalChatSessionRepository(
      documentsDirectory: () async =>
          Directory.fromUri(documents.uri.resolve('missing/')),
    );
    await expectLater(
      unavailable.loadAll(),
      _failure(ChatSessionFailureKind.load),
    );
    await expectLater(
      unavailable.save(storageSnapshot()),
      _failure(ChatSessionFailureKind.save),
    );
    final throws = LocalChatSessionRepository(
      documentsDirectory: () async {
        throw const FileSystemException('synthetic-private-path');
      },
    );
    await expectLater(throws.loadAll(), _failure(ChatSessionFailureKind.load));
    await expectLater(
      throws.save(storageSnapshot()),
      _failure(ChatSessionFailureKind.save),
    );
  });

  test('file at history directory is not mistaken for empty history', () async {
    final blocker = File.fromUri(documents.uri.resolve('chat-sessions-v1'));
    await blocker.writeAsString('synthetic blocker');
    await expectLater(
      repository.loadAll(),
      _failure(ChatSessionFailureKind.load),
    );
    await expectLater(
      repository.save(storageSnapshot()),
      _failure(ChatSessionFailureKind.save),
    );
    expect(await blocker.readAsString(), 'synthetic blocker');
  });

  test(
    'complete snapshot survives reopening and updates replace one file',
    () async {
      final first = storageSnapshot();
      await repository.save(first);
      final firstBytes = await mainFile().readAsBytes();
      final store = _InspectPublicationStore(() async {
        expect(
          await mainFile().readAsBytes(),
          orderedEquals(firstBytes),
          reason: 'The old committed file still exists before rename',
        );
        final loaded = await repository.loadAll();
        expect(loaded.sessions.single.revision, 1);
      });
      final updater = LocalChatSessionRepository(
        documentsDirectory: () async => documents,
        fileStore: store,
      );
      await updater.save(storageSnapshot(revision: 2, draft: 'new draft'));
      final reopened = LocalChatSessionRepository(
        documentsDirectory: () async => documents,
      );
      final loaded = (await reopened.loadAll()).sessions.single;
      expect(loaded.id, first.id);
      expect(loaded.revision, 2);
      expect(loaded.draft, 'new draft');
      expect(loaded.character.name, first.character.name);
      expect(loaded.character.description, first.character.description);
      expect(loaded.character.personality, first.character.personality);
      expect(loaded.character.scenario, first.character.scenario);
      expect(loaded.character.openingMessage, first.character.openingMessage);
      expect(loaded.opening, first.opening);
      expect(
        loaded.turns.single.assistantText,
        first.turns.single.assistantText,
      );
      expect(
        await root.list().toList(),
        hasLength(1),
        reason: 'No pending file on successful rename',
      );
      await reopened.save(storageSnapshot(revision: 2, draft: 'new draft'));
      expect(
        await root.list().toList(),
        hasLength(1),
        reason: 'Equal identical revision is idempotent',
      );
    },
  );

  test('repository roundtrips complete canonical messages and writes the current version', () async {
    final basic = storageSnapshot();
    final source = basic.messageStream;
    final user = source.messages.firstWhere((message) => message.role == ChatMessageRole.user);
    final assistant = source.messages.firstWhere((message) => message.role == ChatMessageRole.assistant && message.id != source.openingMessageId);
    final stream = ChatMessageStream(
      messages: [
        ...source.messages.where((message) => message.id != assistant.id),
        ChatMessageRecord(id: assistant.id, role: assistant.role, name: assistant.name,
          hidden: assistant.hidden, mes: 'selected', createdAt: assistant.createdAt,
          swipes: const ['older', 'selected'], swipeId: 1,
          variables: const [{'choice': 'old'}, {'choice': 'selected'}],
          swipeInfo: const [{}, {'source': 'reply'}], extra: const {'extension': [1, true]}),
        ChatMessageRecord(id: 'msg-system', role: ChatMessageRole.system,
          name: 'narrator', hidden: true, mes: 'aside', createdAt: basic.createdAt),
      ],
      openingMessageId: source.openingMessageId,
      openingVisibility: source.openingVisibility,
      turnLinks: source.turnLinks,
      chatMetadata: const {'variables': {'chat': 1}},
      characterVariables: const {'character': 2},
    );
    await repository.save(basic.copyWith(messageStream: stream));
    final document = jsonDecode(await mainFile().readAsString()) as Map<String, dynamic>;
    expect(document['version'], ChatSessionMapper.currentVersion);
    expect(document.containsKey('turns'), isFalse);
    expect(document.containsKey('opening'), isFalse);
    final loaded = (await repository.loadAll()).sessions.single.messageStream;
    final restoredAssistant = loaded.messages.firstWhere((message) => message.id == assistant.id);
    expect(restoredAssistant.swipes, ['older', 'selected']);
    expect(restoredAssistant.variables.last, {'choice': 'selected'});
    expect(restoredAssistant.swipeInfo.last, {'source': 'reply'});
    expect(restoredAssistant.extra, {'extension': [1, true]});
    expect(loaded.messages.firstWhere((message) => message.id == user.id).mes, user.mes);
    expect(loaded.messages.last.role, ChatMessageRole.system);
    expect(loaded.messages.last.hidden, isTrue);
    expect(loaded.chatVariables, {'chat': 1});
    expect(loaded.characterVariables, {'character': 2});
  });

  test('saving identical v15 contents at the same revision publishes the current version', () async {
    await root.create(recursive: true);
    final legacy = legacySessionDocument(storageSnapshot());
    await mainFile().writeAsString(jsonEncode(legacy));
    final loaded = (await repository.loadAll()).sessions.single;
    expect(jsonDecode(await mainFile().readAsString())['version'], 15);
    await repository.save(loaded);
    final upgraded = await mainFile().readAsBytes();
    expect(jsonDecode(utf8.decode(upgraded))['version'], ChatSessionMapper.currentVersion);
    await repository.save(loaded);
    expect(await mainFile().readAsBytes(), orderedEquals(upgraded));
    final changed = loaded.copyWith(messageStream: loaded.messageStream.copyWith(
      characterVariables: const {'different': true}));
    await expectLater(repository.save(changed), _failure(ChatSessionFailureKind.invalidRecord));
    expect(await mainFile().readAsBytes(), orderedEquals(upgraded));
  });

  test(
    'sessions of the same character stay isolated and sort by update then ID',
    () async {
      final time = DateTime.utc(2026, 1, 2);
      await repository.save(
        storageSnapshot(id: 'session-b', updatedAt: time, draft: 'b'),
      );
      await repository.save(
        storageSnapshot(id: 'session-a', updatedAt: time, draft: 'a'),
      );
      await repository.save(storageSnapshot(id: 'session-old', draft: 'old'));
      final loaded = await repository.loadAll();
      expect(loaded.sessions.map((s) => s.id), [
        'session-a',
        'session-b',
        'session-old',
      ]);
      expect(loaded.sessions.map((s) => s.draft), ['a', 'b', 'old']);
      expect(loaded.sessions.map((s) => s.character.id).toSet(), hasLength(1));
      expect(loaded.hasUnreadableRecords, isFalse);
    },
  );

  test('lower revision never overwrites a newer committed revision', () async {
    await repository.save(storageSnapshot(revision: 3, draft: 'new'));
    final bytes = await mainFile().readAsBytes();
    await repository.save(storageSnapshot(revision: 2, draft: 'old'));
    expect(await mainFile().readAsBytes(), orderedEquals(bytes));
    final reopened = LocalChatSessionRepository(
      documentsDirectory: () async => documents,
    );
    await reopened.save(storageSnapshot(revision: 1));
    expect((await reopened.loadAll()).sessions.single.revision, 3);
  });

  test(
    'equal revision with different contents is a visible conflict',
    () async {
      await repository.save(storageSnapshot());
      final bytes = await mainFile().readAsBytes();
      await expectLater(
        repository.save(storageSnapshot(draft: 'conflicting')),
        _failure(ChatSessionFailureKind.invalidRecord),
      );
      expect(await mainFile().readAsBytes(), orderedEquals(bytes));
    },
  );

  test(
    'same ID cannot silently switch character or creation identity',
    () async {
      await repository.save(storageSnapshot());
      final bytes = await mainFile().readAsBytes();
      for (final incoming in [
        storageSnapshot(
          revision: 2,
          character: storageCharacter(id: 'different-character'),
        ),
        storageSnapshot(revision: 2, createdAt: DateTime.utc(2025, 1, 1)),
      ]) {
        await expectLater(
          repository.save(incoming),
          _failure(ChatSessionFailureKind.invalidRecord),
        );
      }
      expect(await mainFile().readAsBytes(), orderedEquals(bytes));
    },
  );

  test(
    'per-path queue spans instances and delayed old save cannot win',
    () async {
      await repository.save(storageSnapshot());
      final gate = _GatedPublicationStore();
      final first = LocalChatSessionRepository(
        documentsDirectory: () async => documents,
        fileStore: gate,
      );
      final second = LocalChatSessionRepository(
        documentsDirectory: () async => documents,
      );
      final old = first.save(storageSnapshot(revision: 2, draft: 'old'));
      await gate.entered.future;
      final newer = second.save(storageSnapshot(revision: 3, draft: 'new'));
      // Another session does not wait for the held session's file queue.
      await second.save(storageSnapshot(id: 'session-independent'));
      expect((await repository.loadAll()).sessions, hasLength(2));
      gate.release.complete();
      await Future.wait([old, newer]);
      expect(
        (await repository.loadAll()).sessions
            .firstWhere((s) => s.id == 'session-synthetic-1')
            .revision,
        3,
      );
      // Inverse arrival order is also safe after reopening.
      await Future.wait([
        second.save(storageSnapshot(revision: 5, draft: 'latest')),
        first.save(storageSnapshot(revision: 4, draft: 'stale')),
      ]);
      expect((await repository.loadAll()).sessions.first.revision, 5);
    },
  );

  test('readable records survive broken files and uncommitted files are left alone', () async {
    await fixture(storageSnapshot());
    final bad = mainFile('session-bad');
    await bad.writeAsString('{partial');
    final foreign = mainFile('session-foreign');
    await foreign.writeAsBytes(
      ChatSessionMapper.encodeBytes(storageSnapshot(id: 'session-other')),
    );
    final unsafe = mainFile('unsafe-name');
    await unsafe.writeAsString('untrusted');
    final pending = File.fromUri(
      root.uri.resolve('.pending-session-ignored.tmp'),
    );
    await pending.writeAsBytes(
      ChatSessionMapper.encodeBytes(storageSnapshot(id: 'session-pending')),
    );
    final other = File.fromUri(root.uri.resolve('uncommitted.backup'));
    await other.writeAsString('uncommitted');
    final result = await repository.loadAll();
    expect(result.sessions.map((s) => s.id), ['session-synthetic-1']);
    expect(result.hasUnreadableRecords, isTrue);
    expect(await bad.readAsString(), '{partial');
    expect(await unsafe.readAsString(), 'untrusted');
    expect(await pending.exists(), isTrue);
    expect(await other.readAsString(), 'uncommitted');
    expect(await root.list().toList(), hasLength(6));
  });

  test('oversized record is warned but not read or deleted', () async {
    await fixture(storageSnapshot());
    final oversized = mainFile('session-large');
    final handle = await oversized.open(mode: FileMode.write);
    await handle.truncate(ChatSessionMapper.maxFileBytes + 1);
    await handle.close();
    final result = await repository.loadAll();
    expect(result.sessions, hasLength(1));
    expect(result.hasUnreadableRecords, isTrue);
    expect(await oversized.length(), ChatSessionMapper.maxFileBytes + 1);
    await expectLater(
      repository.save(storageSnapshot(id: 'session-large')),
      _failure(ChatSessionFailureKind.tooLarge),
    );
    expect(await oversized.length(), ChatSessionMapper.maxFileBytes + 1);
  });

  test('invalid snapshot never creates files', () async {
    await expectLater(
      repository.save(storageSnapshot(id: 'session-../outside')),
      _failure(ChatSessionFailureKind.invalidRecord),
    );
    await expectLater(
      repository.save(
        storageSnapshot(draft: 'x' * (ChatSessionMapper.maxUserText + 1)),
      ),
      _failure(ChatSessionFailureKind.tooLarge),
    );
    expect(await documents.list().toList(), isEmpty);
  });

  test('generating on disk is recovered but disk is unchanged until new revision save', () async {
    await fixture(
      storageSnapshot(
        draft: '',
        turns: const [
          ChatTurn(
            id: 'turn-1',
            userText: 'original input',
            assistantText: 'partial',
          ),
        ],
      ),
    );
    final before = await mainFile().readAsBytes();
    final recovered = (await repository.loadAll()).sessions.single;
    expect(recovered.wasInterrupted, isTrue);
    expect(recovered.turns.single.status, ChatTurnStatus.stopped);
    expect(recovered.turns.single.failure, ChatFailureKind.interrupted);
    expect(recovered.draft, 'original input');
    expect(recovered.restoredTurnId, 'turn-1');
    expect(await mainFile().readAsBytes(), orderedEquals(before));
    final updated = storageSnapshot(
      revision: 2,
      turns: recovered.turns,
      draft: recovered.draft,
      restoredTurnId: recovered.restoredTurnId,
      failure: recovered.failure,
    );
    await repository.save(updated);
    final loaded = (await repository.loadAll()).sessions.single;
    expect(loaded.wasInterrupted, isFalse);
    expect(loaded.turns.single.assistantText, 'partial');
    expect(loaded.restoredTurnId, 'turn-1');
  });

  test('new draft during generating is retained after reopening', () async {
    await fixture(
      storageSnapshot(
        draft: 'new independent draft',
        turns: const [
          ChatTurn(
            id: 'turn-1',
            userText: 'original input',
            assistantText: 'partial',
          ),
        ],
      ),
    );
    final loaded = (await repository.loadAll()).sessions.single;
    expect(loaded.wasInterrupted, isTrue);
    expect(loaded.draft, 'new independent draft');
    expect(loaded.restoredTurnId, isNull);
  });

  test('canonical data accepts equivalent local DateTime on update', () async {
    final utc = DateTime.utc(2026, 1, 1);
    await repository.save(storageSnapshot(createdAt: utc.toLocal()));
    await repository.save(storageSnapshot(createdAt: utc, revision: 2));
    expect((await repository.loadAll()).sessions.single.revision, 2);
    expect(
      jsonDecode(await mainFile().readAsString())['createdAt'],
      utc.toIso8601String(),
    );
  });
}

final class _InspectPublicationStore extends ChatSessionFileStore {
  _InspectPublicationStore(this.inspect);
  final Future<void> Function() inspect;

  @override
  Future<void> publish(File pending, File destination) async {
    expect(
      pending.parent.path,
      destination.parent.path,
      reason: 'Publication is a same-directory rename',
    );
    final contents = await pending.readAsBytes();
    expect(
      ChatSessionMapper.decode(
        contents,
        fileId: 'session-synthetic-1',
      ).revision,
      2,
    );
    await inspect();
    await super.publish(pending, destination);
  }
}

final class _GatedPublicationStore extends ChatSessionFileStore {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> publish(File pending, File destination) async {
    if (!entered.isCompleted) {
      entered.complete();
      await release.future;
    }
    await super.publish(pending, destination);
  }
}
