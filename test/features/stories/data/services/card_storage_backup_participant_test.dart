// 验证卡片键值备份仅替换自身命名空间，保留修订时间并拒绝超限或畸形文档。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/stories/data/repositories/sqlite_card_storage_repository.dart';
import 'package:nyx/features/stories/data/services/card_storage_backup_participant.dart';

import '../../../tables/in_memory_sqlite_document_store.dart';

void main() {
  late Directory root;
  late Directory stage;
  late InMemorySqliteDocumentStore store;
  late CardStorageBackupParticipant participant;
  late DateTime stamp;
  const namespace = SqliteCardStorageRepository.namespace;

  Future<int> write(String key, String value, {int? revision}) => store.write(
    namespace: namespace,
    key: key,
    expectedRevision: revision,
    document: {'version': 1, 'entries': {'key': value}},
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-card-storage-backup-');
    stage = await Directory('${root.path}/stage').create();
    stamp = DateTime.utc(2026, 11, 29);
    store = InMemorySqliteDocumentStore(now: () => stamp);
    participant = CardStorageBackupParticipant(store);
    for (final other in ['tables_v1', 'rules_v1']) {
      await store.write(
        namespace: other,
        key: 'keep',
        document: {'sentinel': other},
      );
    }
  });

  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });

  test('publish and rollback preserve other namespaces and full record metadata', () async {
    await write('session:saved', 'first');
    stamp = stamp.add(const Duration(minutes: 1));
    await write('session:saved', 'backup', revision: 1);
    final backedUp = (await store.read(namespace, 'session:saved'))!;
    final collection = await participant.collect(stage);
    expect(collection.skippedEntries, 0);
    expect(collection.files, hasLength(1));
    await participant.validate(stage);
    stamp = stamp.add(const Duration(minutes: 1));
    await write('session:saved', 'local', revision: 2);
    await write('session:local-only', 'local-only');
    final local = (await store.read(namespace, 'session:saved'))!;

    final commit = await participant.publish(stage, Directory('${root.path}/rollback'));
    final restored = (await store.read(namespace, 'session:saved'))!;
    expect(restored.document, backedUp.document);
    expect(restored.revision, backedUp.revision);
    expect(restored.updatedAt, backedUp.updatedAt);
    expect(await store.read(namespace, 'session:local-only'), isNull);
    for (final other in ['tables_v1', 'rules_v1']) {
      final untouched = (await store.read(other, 'keep'))!;
      expect(untouched.document, {'sentinel': other});
      expect(untouched.revision, 1);
    }

    await commit.rollback();
    final previous = (await store.read(namespace, 'session:saved'))!;
    expect(previous.document, local.document);
    expect(previous.revision, local.revision);
    expect(previous.updatedAt, local.updatedAt);
    expect((await store.read(namespace, 'session:local-only'))!.document,
      {'version': 1, 'entries': {'key': 'local-only'}});
    for (final other in ['tables_v1', 'rules_v1']) {
      expect((await store.read(other, 'keep'))!.document, {'sentinel': other});
    }
  });

  test('empty card partition removes only card storage and can roll back', () async {
    await write('session:local', 'value');
    final commit = await participant.publish(stage, Directory('${root.path}/rollback'));
    expect(await store.readNamespace(namespace), isEmpty);
    expect(await store.read('tables_v1', 'keep'), isNotNull);
    expect(await store.read('rules_v1', 'keep'), isNotNull);
    await commit.rollback();
    expect((await store.read(namespace, 'session:local'))!.document,
      {'version': 1, 'entries': {'key': 'value'}});
  });

  test('canonical hashed session keys and Unicode entry values are accepted', () async {
    final key = 'session-hash:${'a' * 64}';
    await write(key, '本地卡片数据');
    final collection = await participant.collect(stage);
    expect(collection.skippedEntries, 0);
    expect(collection.files, hasLength(1));
    await participant.validate(stage);
  });

  test('invalid document fields, identity and entry limits are rejected', () {
    SqliteRecord record(Map<String, Object?> document, {String key = 'session:one'}) =>
      SqliteRecord(namespace: namespace, key: key, document: document,
        revision: 1, updatedAt: stamp);
    for (final document in <Map<String, Object?>>[
      {'version': 1.0, 'entries': <String, String>{}},
      {'version': 1, 'entries': <String, String>{}, 'unknown': true},
      {'version': 1, 'entries': {'': 'empty key'}},
      {'version': 1, 'entries': {'key': 1}},
      {'version': 1, 'entries': {'x' * (SqliteCardStorageRepository.maxKeyBytes + 1): 'value'}},
      {'version': 1, 'entries': {'key': 'x' * (SqliteCardStorageRepository.maxValueBytes + 1)}},
      {'version': 1, 'entries': {
        for (var index = 0; index <= SqliteCardStorageRepository.maxEntries; index++)
          'key-$index': 'value',
      }},
    ]) {
      expect(() => participant.validateDocument(record(document)), throwsFormatException);
    }
    for (final key in ['plain', 'session:', 'session-hash:${'a' * 63}']) {
      expect(() => participant.validateDocument(record(
        {'version': 1, 'entries': <String, String>{}}, key: key,
      )), throwsFormatException);
    }
  });

  test('mismatched staged namespace is rejected before any database replacement', () async {
    await write('session:one', 'before');
    final collection = await participant.collect(stage);
    final file = File('${stage.path}/${collection.files.single.relativePath}');
    final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    raw['namespace'] = 'tables_v1';
    await file.writeAsString(jsonEncode(raw));
    await expectLater(
      participant.publish(stage, Directory('${root.path}/rollback')),
      throwsA(isA<FormatException>()),
    );
    expect((await store.read(namespace, 'session:one'))!.document,
      {'version': 1, 'entries': {'key': 'before'}});
    expect((await store.read('tables_v1', 'keep'))!.document,
      {'sentinel': 'tables_v1'});
  });
}
