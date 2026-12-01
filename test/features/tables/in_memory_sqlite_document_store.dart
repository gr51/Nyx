// 为表格测试提供可控制提交时机的内存 SQLite 文档存储。
import 'dart:async';
import 'dart:convert';

import 'package:nyx/core/storage/sqlite_document_store.dart';

final class InMemorySqliteDocumentStore
    implements SqliteNamespaceStore, SqliteGuardedDocumentStore {
  InMemorySqliteDocumentStore({required this.now});

  final DateTime Function() now;
  final _namespaces = <String, Map<String, SqliteRecord>>{};
  PendingSqliteWrite? _nextWrite;
  bool _closed = false;
  int writeAttempts = 0;

  PendingSqliteWrite pauseNextWrite() {
    if (_nextWrite != null) throw StateError('已有等待中的写入闸门');
    return _nextWrite = PendingSqliteWrite();
  }

  void _checkOpen() {
    if (_closed) {
      throw const SqliteStoreException(SqliteStoreIssue.unavailable, '已关闭');
    }
  }

  static const _conflict = SqliteStoreException(
    SqliteStoreIssue.conflict,
    '快照已变更',
  );

  static Map<String, Object?> _copyDocument(Map<String, Object?> document) =>
      jsonDecode(jsonEncode(document)) as Map<String, Object?>;

  static SqliteRecord _copyRecord(SqliteRecord record) => SqliteRecord(
    namespace: record.namespace,
    key: record.key,
    document: _copyDocument(record.document),
    revision: record.revision,
    updatedAt: record.updatedAt,
  );

  @override
  Future<SqliteRecord?> read(String namespace, String key) async {
    _checkOpen();
    final record = _namespaces[namespace]?[key];
    return record == null ? null : _copyRecord(record);
  }

  @override
  Future<List<SqliteRecord>> list(String namespace, {int limit = 100}) async {
    final records = await readNamespace(namespace);
    return records.take(limit).toList();
  }

  @override
  Future<int> write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
  }) => _write(
    namespace: namespace,
    key: key,
    document: document,
    expectedRevision: expectedRevision,
  );

  /// 修订号核对后、提交前再核对业务发布条件，与真实存储的事务内检查一致。
  @override
  Future<int> writeGuarded({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
    required bool Function() canPublish,
  }) => _write(
    namespace: namespace,
    key: key,
    document: document,
    expectedRevision: expectedRevision,
    canPublish: canPublish,
  );

  Future<int> _write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    required int? expectedRevision,
    bool Function()? canPublish,
  }) async {
    _checkOpen();
    writeAttempts++;
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    checkSqliteDocument(document);
    final copy = _copyDocument(document);
    final gate = _nextWrite;
    _nextWrite = null;
    if (gate != null) {
      gate._entered.complete();
      final failure = await gate._outcome.future;
      if (failure != null) throw failure;
      _checkOpen();
    }

    final records = _namespaces[namespace] ??= {};
    final current = records[key];
    if (current?.revision != expectedRevision) throw _conflict;
    if (canPublish != null && !canPublish()) {
      throw const SqliteDocumentWriteRejected();
    }
    final revision = (current?.revision ?? 0) + 1;
    records[key] = SqliteRecord(
      namespace: namespace,
      key: key,
      document: copy,
      revision: revision,
      updatedAt: now().toUtc(),
    );
    return revision;
  }

  @override
  Future<void> delete({
    required String namespace,
    required String key,
    required int expectedRevision,
  }) async {
    _checkOpen();
    final records = _namespaces[namespace];
    if (records?[key]?.revision != expectedRevision) throw _conflict;
    records!.remove(key);
  }

  @override
  Future<List<String>> namespaces() async {
    _checkOpen();
    return _namespaces.keys
        .where((key) => _namespaces[key]!.isNotEmpty)
        .toList()
      ..sort();
  }

  @override
  Future<List<SqliteRecord>> readNamespace(String namespace) async {
    _checkOpen();
    checkSqliteNamespace(namespace);
    final records = _namespaces[namespace]?.values ?? const <SqliteRecord>[];
    if (records.length > 30000) throw _invalidSnapshot;
    return records.map(_copyRecord).toList()
      ..sort((a, b) => a.key.compareTo(b.key));
  }

  static const _invalidSnapshot = SqliteStoreException(
    SqliteStoreIssue.invalidInput,
    '分区快照无效',
  );

  @override
  Future<void> replaceNamespace(
    String namespace,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) async {
    _checkOpen();
    checkSqliteNamespace(namespace);
    final current = _namespaces[namespace] ?? const <String, SqliteRecord>{};
    if (current.length != expectedRecords.length ||
        expectedRecords.map((record) => record.key).toSet().length !=
            expectedRecords.length) {
      throw _conflict;
    }
    for (final expected in expectedRecords) {
      final actual = current[expected.key];
      if (actual == null ||
          expected.namespace != actual.namespace ||
          expected.revision != actual.revision ||
          !expected.updatedAt.isAtSameMomentAs(actual.updatedAt) ||
          jsonEncode(expected.document) != jsonEncode(actual.document)) {
        throw _conflict;
      }
    }
    if (records.length > 30000) throw _invalidSnapshot;
    final replacement = <String, SqliteRecord>{};
    for (final record in records) {
      checkSqliteKey(record.key);
      checkSqliteDocument(record.document);
      if (record.namespace != namespace ||
          record.revision < 1 ||
          replacement.containsKey(record.key)) {
        throw _invalidSnapshot;
      }
      replacement[record.key] = _copyRecord(record);
    }
    _namespaces[namespace] = replacement;
  }

  @override
  Future<void> close() async {
    _closed = true;
  }
}

final class PendingSqliteWrite {
  final _entered = Completer<void>();
  final _outcome = Completer<SqliteStoreException?>();

  Future<void> get entered => _entered.future;

  void release({SqliteStoreException? failure}) {
    if (!_outcome.isCompleted) _outcome.complete(failure);
  }
}
