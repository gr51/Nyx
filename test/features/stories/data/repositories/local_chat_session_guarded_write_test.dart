// 验证卡片写入共享会话存储队列，按磁盘版本与原子改名准入前的租约拒绝迟到写入。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/data/services/chat_session_file_store.dart';

import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  late Directory documents;
  late LocalChatSessionRepository repository;
  setUp(() async {
    documents = await Directory.systemTemp.createTemp('nyx-card-guard-');
    repository = LocalChatSessionRepository(
      documentsDirectory: () async => documents,
    );
    await repository.save(storageSnapshot());
  });
  tearDown(() async {
    await LocalChatSessionRepository.drainWrites();
    await documents.delete(recursive: true);
  });

  test('requires exact stored revision and preserves previous document on conflict', () async {
    await repository.save(storageSnapshot(revision: 3));
    expect(
      await repository.saveGuarded(
        storageSnapshot(revision: 2),
        expectedRevision: 1,
        isCurrent: () => true,
      ),
      isFalse,
    );
    expect((await repository.loadAll()).sessions.single.revision, 3);
  });

  test('revocation while staging never reaches atomic publication', () async {
    final store = _StagingGate();
    final guarded = LocalChatSessionRepository(
      documentsDirectory: () async => documents,
      fileStore: store,
    );
    var current = true;
    final pending = guarded.saveGuarded(
      storageSnapshot(revision: 2),
      expectedRevision: 1,
      isCurrent: () => current,
    );
    await store.entered.future;
    current = false;
    store.release.complete();
    expect(await pending, isFalse);
    expect(store.publications, 0);
    expect((await repository.loadAll()).sessions.single.revision, 1);
  });

  test('revocation inside publication validation is checked before rename admission', () async {
    final store = _PublicationGate();
    final guarded = LocalChatSessionRepository(
      documentsDirectory: () async => documents,
      fileStore: store,
    );
    var current = true;
    final pending = guarded.saveGuarded(
      storageSnapshot(revision: 2),
      expectedRevision: 1,
      isCurrent: () => current,
    );
    await store.entered.future;
    current = false;
    store.release.complete();
    expect(await pending, isFalse);
    expect((await repository.loadAll()).sessions.single.revision, 1);
  });

  test(
    'ordinary saves and guarded writes serialize across repository instances',
    () async {
      final store = _StagingGate();
      final guarded = LocalChatSessionRepository(
        documentsDirectory: () async => documents,
        fileStore: store,
      );
      final pending = guarded.saveGuarded(
        storageSnapshot(revision: 2),
        expectedRevision: 1,
        isCurrent: () => true,
      );
      await store.entered.future;
      final later = repository.save(storageSnapshot(revision: 3));
      store.release.complete();
      expect(await pending, isTrue);
      await later;
      expect((await repository.loadAll()).sessions.single.revision, 3);
    },
  );
}

final class _StagingGate extends ChatSessionFileStore {
  final entered = Completer<void>();
  final release = Completer<void>();
  int publications = 0;
  @override
  Future<File> stage(Directory root, String id, List<int> bytes) async {
    final file = await super.stage(root, id, bytes);
    entered.complete();
    await release.future;
    return file;
  }

  @override
  Future<bool> publishGuarded(
    File pending,
    File destination, {
    required bool Function() isCurrent,
  }) {
    publications++;
    return super.publishGuarded(pending, destination, isCurrent: isCurrent);
  }
}

final class _PublicationGate extends ChatSessionFileStore {
  final entered = Completer<void>();
  final release = Completer<void>();
  @override
  Future<bool> publishGuarded(
    File pending,
    File destination, {
    required bool Function() isCurrent,
  }) async {
    entered.complete();
    await release.future;
    return super.publishGuarded(pending, destination, isCurrent: isCurrent);
  }
}
