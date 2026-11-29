// 验证会话级卡片 localStorage 的 SQLite 持久化读写、删除与清空隔离。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/stories/data/repositories/sqlite_card_storage_repository.dart';

final class TestCardSqliteStore implements SqliteDocumentStore {
  final Map<(String, String), SqliteRecord> _records = {};
  bool failWrite = false;
  Future<void>? writeGate;
  final writeEntered = Completer<void>();

  @override
  Future<SqliteRecord?> read(String namespace, String key) async =>
      _records[(namespace, key)];

  @override
  Future<List<SqliteRecord>> list(String namespace, {int limit = 100}) async =>
      [
        for (final entry in _records.entries)
          if (entry.key.$1 == namespace) entry.value,
      ].take(limit).toList();

  @override
  Future<int> write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
  }) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    checkSqliteDocument(document);
    if (!writeEntered.isCompleted) writeEntered.complete();
    await writeGate;
    if (failWrite) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'write failed',
      );
    }
    final existing = _records[(namespace, key)];
    if (expectedRevision == null) {
      if (existing != null) {
        throw const SqliteStoreException(
          SqliteStoreIssue.conflict,
          'already exists',
        );
      }
    } else if (existing == null || existing.revision != expectedRevision) {
      throw const SqliteStoreException(
        SqliteStoreIssue.conflict,
        'revision mismatch',
      );
    }
    final nextRev = (existing?.revision ?? 0) + 1;
    _records[(namespace, key)] = SqliteRecord(
      namespace: namespace,
      key: key,
      document: (jsonDecode(jsonEncode(document)) as Map)
          .cast<String, Object?>(),
      revision: nextRev,
      updatedAt: DateTime.now().toUtc(),
    );
    return nextRev;
  }

  @override
  Future<void> delete({
    required String namespace,
    required String key,
    required int expectedRevision,
  }) async {
    _records.remove((namespace, key));
  }

  @override
  Future<List<String>> namespaces() async =>
      _records.keys.map((k) => k.$1).toSet().toList();

  @override
  Future<void> close() async {}
}

void main() {
  test('按会话隔离读写、删除与清空卡片 localStorage 并跨实例恢复', () async {
    final store = TestCardSqliteStore();
    final repoA = SqliteCardStorageRepository(store: store);

    expect(await repoA.readAll('session-1'), isEmpty);

    await repoA.setItem('session-1', 'dq_profile', '{"name":"墨白"}');
    await repoA.setItem('session-1', 'tab', 'custom');
    await repoA.setItem('session-2', 'dq_profile', '{"name":"凌霜"}');

    // 重新构造仓库模拟重启恢复。
    final repoB = SqliteCardStorageRepository(store: store);
    expect(await repoB.readAll('session-1'), {
      'dq_profile': '{"name":"墨白"}',
      'tab': 'custom',
    });
    expect(await repoB.readAll('session-2'), {'dq_profile': '{"name":"凌霜"}'});

    await repoB.removeItem('session-1', 'tab');
    expect(await repoB.readAll('session-1'), {'dq_profile': '{"name":"墨白"}'});

    await repoB.clear('session-1');
    expect(await repoB.readAll('session-1'), isEmpty);
    expect(await repoB.readAll('session-2'), {'dq_profile': '{"name":"凌霜"}'});
  });

  test('恢复超过64KB且包含换行、Unicode、JSON转义的原始字符串', () async {
    final store = TestCardSqliteStore();
    final repo = SqliteCardStorageRepository(store: store);
    final value = '${'故事\n' * 23000}{"name":"墨白","path":"C:\\card"}\r\n😀';
    expect(value.length, greaterThan(65536));
    await repo.setItem('large', 'json\n键', value);
    final restored = await SqliteCardStorageRepository(store: store)
        .readAll('large');
    expect(restored, {'json\n键': value});
    expect(() => restored['other'] = '', throwsUnsupportedError);
  });

  test('同实例串行读写与跨实例CAS重试不丢失键值', () async {
    final store = TestCardSqliteStore();
    final a = SqliteCardStorageRepository(store: store);
    final b = SqliteCardStorageRepository(store: store);
    final writes = [
      a.setItem('session', 'a', 'first'),
      a.setItem('session', 'b', 'second'),
      b.setItem('session', 'c', 'third'),
    ];
    final read = a.readAll('session');
    await Future.wait(writes);
    expect(await read, containsPair('b', 'second'));
    expect(await b.readAll('session'), {
      'a': 'first',
      'b': 'second',
      'c': 'third',
    });
  });

  test('失败写入不产生游离异步异常且后续队列可恢复', () async {
    final store = TestCardSqliteStore()..failWrite = true;
    final repo = SqliteCardStorageRepository(store: store);
    await expectLater(
      repo.setItem('session', 'failed', 'value'),
      throwsStateError,
    );
    await Future<void>.delayed(Duration.zero);
    store.failWrite = false;
    await repo.setItem('session', 'ok', 'saved');
    expect(await repo.readAll('session'), {'ok': 'saved'});
  });

  test('安全会话键兼容旧记录，特殊字符和长会话键无截断碰撞', () async {
    final store = TestCardSqliteStore();
    final repo = SqliteCardStorageRepository(store: store);
    final sessions = [
      'safe-1',
      'a/b',
      'ab',
      '会话一',
      '会话二',
      '${'x' * 180}a',
      '${'x' * 180}b',
    ];
    for (final id in sessions) {
      await repo.setItem(id, 'id', id);
    }
    for (final id in sessions) {
      expect(await repo.readAll(id), {'id': id});
    }
    expect(
      (await store.list(SqliteCardStorageRepository.namespace)).length,
      sessions.length,
    );
    expect(
      await store.read(SqliteCardStorageRepository.namespace, 'session:safe-1'),
      isNotNull,
    );
  });

  test('按UTF8字节和编码文档总量拒绝越界而不覆盖已存值', () async {
    final store = TestCardSqliteStore();
    final repo = SqliteCardStorageRepository(store: store);
    await repo.setItem(
      'quota',
      'value',
      'x' * SqliteCardStorageRepository.maxValueBytes,
    );
    expect(() => repo.setItem('quota', 'value', '中' * 90000), throwsStateError);
    expect(() => repo.setItem('quota', '键' * 171, ''), throwsStateError);
    await repo.setItem(
      'quota',
      'second',
      'x' * SqliteCardStorageRepository.maxValueBytes,
    );
    await expectLater(
      repo.setItem(
        'quota',
        'third',
        'x' * SqliteCardStorageRepository.maxValueBytes,
      ),
      throwsStateError,
    );
    expect((await repo.readAll('quota')).keys, ['value', 'second']);
  });

  test('不支持或损坏的存储文档读写均拒绝且保留原文档', () async {
    for (final doc in <Map<String, Object?>>[
      {
        'version': 2,
        'entries': {'keep': 'original'},
      },
      {
        'version': 1,
        'entries': {'invalid': 42},
      },
    ]) {
      final store = TestCardSqliteStore();
      await store.write(
        namespace: SqliteCardStorageRepository.namespace,
        key: 'session:bad',
        document: doc,
      );
      final repo = SqliteCardStorageRepository(store: store);
      await expectLater(repo.readAll('bad'), throwsStateError);
      await expectLater(repo.setItem('bad', 'new', 'value'), throwsStateError);
      expect(
        (await store.read(
          SqliteCardStorageRepository.namespace,
          'session:bad',
        ))!.document,
        doc,
      );
    }
  });
}
