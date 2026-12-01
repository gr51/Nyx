// 为回收站测试提供可失败、可预置损坏数据的内存 SQLite 命名空间与原子批次存储。
import 'dart:async';
import 'dart:convert';

import 'package:nyx/core/storage/sqlite_document_batch.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';

final class TrashTestStore
    implements SqliteNamespaceStore, SqliteAtomicBatchStore {
  TrashTestStore({required this.now});

  final DateTime Function() now;
  final _namespaces = <String, Map<String, SqliteRecord>>{};
  bool failBatchWrites = false;
  bool _closed = false;

  static const _conflict = SqliteStoreException(
    SqliteStoreIssue.conflict,
    '记录已变更',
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

  /// 绕过解码校验写入任意行，供损坏索引与迁移测试预置数据。
  void seed(
    String namespace,
    String key,
    Map<String, Object?> document, {
    int revision = 1,
  }) {
    (_namespaces[namespace] ??= {})[key] = SqliteRecord(
      namespace: namespace,
      key: key,
      document: _copyDocument(document),
      revision: revision,
      updatedAt: now().toUtc(),
    );
  }

  void _checkOpen() {
    if (_closed) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        '存储已关闭',
      );
    }
  }

  @override
  Future<SqliteRecord?> read(String namespace, String key) async {
    _checkOpen();
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    final record = _namespaces[namespace]?[key];
    return record == null ? null : _copyRecord(record);
  }

  @override
  Future<List<SqliteRecord>> list(String namespace, {int limit = 100}) async {
    final records = await readNamespace(namespace);
    return records.take(limit).toList();
  }

  @override
  Future<List<SqliteRecord>> readNamespace(String namespace) async {
    _checkOpen();
    checkSqliteNamespace(namespace);
    final records = _namespaces[namespace]?.values ?? const <SqliteRecord>[];
    return records.map(_copyRecord).toList()
      ..sort((a, b) => a.key.compareTo(b.key));
  }

  @override
  Future<int> write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
  }) async {
    _checkOpen();
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    checkSqliteDocument(document);
    final records = _namespaces[namespace] ??= {};
    final current = records[key];
    if (current?.revision != expectedRevision) throw _conflict;
    final revision = (current?.revision ?? 0) + 1;
    records[key] = SqliteRecord(
      namespace: namespace,
      key: key,
      document: _copyDocument(document),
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
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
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
  Future<void> replaceNamespace(
    String namespace,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) async {
    _checkOpen();
    checkSqliteNamespace(namespace);
    final current = _namespaces[namespace] ?? const <String, SqliteRecord>{};
    if (current.length != expectedRecords.length) throw _conflict;
    for (final expected in expectedRecords) {
      final actual = current[expected.key];
      if (actual == null ||
          expected.namespace != actual.namespace ||
          expected.revision != actual.revision) {
        throw _conflict;
      }
    }
    _namespaces[namespace] = {
      for (final record in records) record.key: _copyRecord(record),
    };
  }

  @override
  Future<void> applyDocumentBatch({
    required List<SqliteDocumentExpectation> expected,
    required List<SqliteRecord> upserts,
    required List<SqliteDocumentKey> deletes,
    bool Function()? canPublish,
  }) async {
    _checkOpen();
    if (failBatchWrites) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        '测试注入的回收站写入失败',
      );
    }
    if (canPublish != null && !canPublish()) {
      throw const SqliteDocumentWriteRejected();
    }
    final expectedKeys = <String>{};
    for (final entry in expected) {
      checkSqliteNamespace(entry.namespace);
      checkSqliteKey(entry.key);
      if (!expectedKeys.add('${entry.namespace}\u0000${entry.key}')) {
        throw const SqliteStoreException(
          SqliteStoreIssue.invalidInput,
          '重复的期待键',
        );
      }
      final current = _namespaces[entry.namespace]?[entry.key];
      if (current?.revision != entry.revision) throw _conflict;
    }
    // 先完整校验，再一次性写入，避免批次中途失败留下部分更改。
    final next = <String, Map<String, SqliteRecord>>{
      for (final entry in _namespaces.entries)
        entry.key: Map<String, SqliteRecord>.of(entry.value),
    };
    for (final record in upserts) {
      checkSqliteNamespace(record.namespace);
      checkSqliteKey(record.key);
      checkSqliteDocument(record.document);
      final table = next[record.namespace] ??= {};
      final current = table[record.key];
      if (current != null && current.revision + 1 != record.revision) {
        throw _conflict;
      }
      if (current == null && record.revision != 1) throw _conflict;
      table[record.key] = _copyRecord(record);
    }
    for (final key in deletes) {
      checkSqliteNamespace(key.namespace);
      checkSqliteKey(key.key);
      next[key.namespace]?.remove(key.key);
    }
    if (canPublish != null && !canPublish()) {
      throw const SqliteDocumentWriteRejected();
    }
    _namespaces
      ..clear()
      ..addAll(next);
  }

  @override
  Future<void> close() async {
    _closed = true;
  }
}
