// 集中处理 SQLite 文档的修订校验、原子批次和分区替换事务，不依赖具体数据库驱动。
import 'dart:convert';

import 'sqlite_document_batch.dart';
import 'sqlite_document_store.dart';

const sqliteNamespaceSnapshotLimit = 30000;

/// 写入前已编码的 JSON 和以微秒计的时间戳。
typedef SqliteDocumentRow = ({
  String namespace,
  String key,
  int revision,
  String document,
  int updatedAt,
});

/// 回调成功后提交；回调抛出时回滚并转发异常。
typedef SqliteDocumentTransactionRunner = Future<T> Function<T>(
  Future<T> Function(SqliteDocumentTransaction) action,
);

/// 所有操作使用调用方开启的同一个事务，不通过外部连接执行。
abstract interface class SqliteDocumentTransaction {
  Future<int?> readRevision(String namespace, String key);

  Future<bool> matchesRevision(String namespace, String key, int revision);

  Future<void> writeDocument(SqliteDocumentRow row, {required bool insert});

  Future<void> deleteDocument(String namespace, String key);

  /// 读取事务内的完整分区；超过 [sqliteNamespaceSnapshotLimit] 时失败。
  Future<List<SqliteRecord>> readNamespace(String namespace);

  Future<void> replaceNamespace(String namespace, List<SqliteDocumentRow> rows);
}

/// 恢复标记与文档操作共用调用方的事务；普通驱动可不提供此能力。
abstract interface class SqliteRestoreDocumentTransaction
    implements SqliteDocumentTransaction {
  Future<String?> readRestoreTransactionId(String namespace);

  Future<void> markRestoreNamespace(String namespace, String transactionId);

  Future<void> forgetRestoreNamespace(String namespace, String transactionId);
}

final class SqliteDocumentTransactions {
  /// `readNamespace` 使用存储的普通读取路径，在数据库不存在时不创建它。
  SqliteDocumentTransactions({
    required this._run,
    required this._readNamespace,
    this._hasDatabase,
  });

  final SqliteDocumentTransactionRunner _run;
  final Future<List<SqliteRecord>> Function(String) _readNamespace;
  final Future<bool> Function()? _hasDatabase;

  Future<int> write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
    bool Function()? canPublish,
  }) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    final encoded = encodeSqliteDocument(document);
    if (expectedRevision != null && expectedRevision <= 0) {
      throw const SqliteStoreException(
        SqliteStoreIssue.invalidInput,
        'Invalid expected revision',
      );
    }
    return _run<int>((txn) async {
      final current = await txn.readRevision(namespace, key);
      if (expectedRevision == null) {
        if (current != null) {
          throw const SqliteStoreException(
            SqliteStoreIssue.conflict,
            'SQLite document already exists',
          );
        }
      } else if (current != expectedRevision) {
        throw const SqliteStoreException(
          SqliteStoreIssue.conflict,
          'SQLite document revision changed',
        );
      }
      if (canPublish?.call() == false) {
        throw const SqliteDocumentWriteRejected();
      }
      final next = (current ?? 0) + 1;
      await txn.writeDocument((
        namespace: namespace,
        key: key,
        revision: next,
        document: encoded,
        updatedAt: DateTime.now().microsecondsSinceEpoch,
      ), insert: current == null);
      if (canPublish?.call() == false) {
        throw const SqliteDocumentWriteRejected();
      }
      return next;
    });
  }

  Future<void> delete({
    required String namespace,
    required String key,
    required int expectedRevision,
  }) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    if (expectedRevision <= 0) {
      throw const SqliteStoreException(
        SqliteStoreIssue.invalidInput,
        'Invalid expected revision',
      );
    }
    await _run<void>((txn) async {
      if (!await txn.matchesRevision(namespace, key, expectedRevision)) {
        throw const SqliteStoreException(
          SqliteStoreIssue.conflict,
          'SQLite document revision changed',
        );
      }
      await txn.deleteDocument(namespace, key);
    });
  }

  Future<void> applyDocumentBatch({
    required List<SqliteDocumentExpectation> expected,
    required List<SqliteRecord> upserts,
    required List<SqliteDocumentKey> deletes,
    bool Function()? canPublish,
  }) async {
    // 在开启事务前固定全部输入，防止等待期间调用方修改批次内容。
    final expectations = <(String, String), int?>{};
    for (final item in expected) {
      checkSqliteNamespace(item.namespace);
      checkSqliteKey(item.key);
      final revision = item.revision;
      if (revision != null && revision <= 0) {
        throw const SqliteStoreException(
          SqliteStoreIssue.invalidInput,
          'Invalid expected revision',
        );
      }
      final key = (item.namespace, item.key);
      if (expectations.containsKey(key)) {
        throw const SqliteStoreException(
          SqliteStoreIssue.invalidInput,
          'Duplicate SQLite batch expectation',
        );
      }
      expectations[key] = revision;
    }

    final mutationKeys = <(String, String)>{};
    void checkMutation(String namespace, String documentKey) {
      checkSqliteNamespace(namespace);
      checkSqliteKey(documentKey);
      final key = (namespace, documentKey);
      if (!mutationKeys.add(key)) {
        throw const SqliteStoreException(
          SqliteStoreIssue.invalidInput,
          'Duplicate or overlapping SQLite batch mutation',
        );
      }
      if (!expectations.containsKey(key)) {
        throw const SqliteStoreException(
          SqliteStoreIssue.invalidInput,
          'Missing SQLite batch expectation',
        );
      }
    }

    final encodedUpserts = <({SqliteDocumentRow row, bool insert})>[];
    for (final record in upserts) {
      checkMutation(record.namespace, record.key);
      final previous = expectations[(record.namespace, record.key)];
      if (record.revision <= 0 || record.revision != (previous ?? 0) + 1) {
        throw const SqliteStoreException(
          SqliteStoreIssue.invalidInput,
          'Invalid SQLite batch upsert revision',
        );
      }
      encodedUpserts.add((
        row: (
          namespace: record.namespace,
          key: record.key,
          revision: record.revision,
          document: encodeSqliteDocument(record.document),
          updatedAt: record.updatedAt.microsecondsSinceEpoch,
        ),
        insert: previous == null,
      ));
    }

    final deleteKeys = <(String, String)>[];
    for (final item in deletes) {
      checkMutation(item.namespace, item.key);
      final key = (item.namespace, item.key);
      if (expectations[key] != null) deleteKeys.add(key);
    }
    if (expectations.isEmpty && canPublish == null) return;

    await _run<void>((txn) async {
      for (final entry in expectations.entries) {
        final current = await txn.readRevision(entry.key.$1, entry.key.$2);
        if (current != entry.value) {
          throw const SqliteStoreException(
            SqliteStoreIssue.conflict,
            'SQLite document revision changed',
          );
        }
      }
      if (canPublish?.call() == false) {
        throw const SqliteDocumentWriteRejected();
      }
      for (final upsert in encodedUpserts) {
        await txn.writeDocument(upsert.row, insert: upsert.insert);
      }
      for (final key in deleteKeys) {
        await txn.deleteDocument(key.$1, key.$2);
      }
      if (canPublish?.call() == false) {
        throw const SqliteDocumentWriteRejected();
      }
    });
  }

  Future<void> replaceNamespace(
    String namespace,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) async {
    checkSqliteNamespace(namespace);
    final keys = <String>{};
    final encoded = <SqliteDocumentRow>[];
    if (records.length > sqliteNamespaceSnapshotLimit) {
      throw const SqliteStoreException(
        SqliteStoreIssue.invalidInput,
        'SQLite namespace snapshot is too large',
      );
    }
    for (final record in records) {
      checkSqliteKey(record.key);
      final encodedDocument = encodeSqliteDocument(record.document);
      if (record.namespace != namespace ||
          record.revision < 1 ||
          !keys.add(record.key)) {
        throw const SqliteStoreException(
          SqliteStoreIssue.invalidInput,
          'Invalid SQLite namespace snapshot',
        );
      }
      encoded.add((
        namespace: namespace,
        key: record.key,
        revision: record.revision,
        document: encodedDocument,
        updatedAt: record.updatedAt.microsecondsSinceEpoch,
      ));
    }
    // 在第一次等待之前冻结比较基线，避免调用方改动 CAS 的期望快照。
    final expected =
        <
          String,
          ({String namespace, int revision, int stamp, String document})
        >{};
    var expectedDuplicate = false;
    for (final record in expectedRecords) {
      if (expected.containsKey(record.key)) expectedDuplicate = true;
      expected[record.key] = (
        namespace: record.namespace,
        revision: record.revision,
        stamp: record.updatedAt.microsecondsSinceEpoch,
        document: _canonicalJson(record.document),
      );
    }
    final expectedCount = expectedRecords.length;
    // 空分区的空快照仍走存储的无建库读取路径。
    if (encoded.isEmpty &&
        expectedCount == 0 &&
        (await _readNamespace(namespace)).isEmpty) {
      return;
    }
    await _run<void>((txn) async {
      final current = await txn.readNamespace(namespace);
      final remaining = Map.of(expected);
      if (expectedDuplicate ||
          current.length != expectedCount ||
          remaining.length != expectedCount ||
          current.any((record) {
            final old = remaining.remove(record.key);
            return old == null ||
                record.namespace != namespace ||
                old.namespace != namespace ||
                old.revision != record.revision ||
                old.stamp != record.updatedAt.microsecondsSinceEpoch ||
                old.document != _canonicalJson(record.document);
          }) ||
          remaining.isNotEmpty) {
        throw const SqliteStoreException(
          SqliteStoreIssue.conflict,
          'SQLite namespace changed during backup publication',
        );
      }
      await txn.replaceNamespace(namespace, encoded);
    });
  }

  Future<void> publishRestoreNamespace(
    String namespace,
    String transactionId,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(transactionId);
    // 所有可变输入在第一次等待前编码，固定发布内容和完整 CAS 基线。
    final replacement = _encodeRestoreSnapshot(namespace, records);
    final expected = _encodeRestoreSnapshot(namespace, expectedRecords);
    await _run<void>((transaction) async {
      final txn = _restoreTransaction(transaction);
      final owner = await txn.readRestoreTransactionId(namespace);
      _checkRestoreOwner(owner, transactionId);
      final current = await txn.readNamespace(namespace);
      if (owner != null) {
        // 已提交但回执丢失时只确认当前仍是本事务的新快照，不再次覆盖。
        _checkRestoreSnapshot(namespace, current, replacement);
        return;
      }
      _checkRestoreSnapshot(namespace, current, expected);
      await txn.replaceNamespace(namespace, [
        for (final item in replacement) item.row,
      ]);
      // 空分区也写标记，确保重启后能区分未发布与已发布为空。
      await txn.markRestoreNamespace(namespace, transactionId);
    });
  }

  Future<void> rollbackRestoreNamespace(
    String namespace,
    String transactionId,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(transactionId);
    final previous = _encodeRestoreSnapshot(namespace, records);
    final published = _encodeRestoreSnapshot(namespace, expectedRecords);
    if (_hasDatabase != null && !await _hasDatabase()) return;
    await _run<void>((transaction) async {
      final txn = _restoreTransaction(transaction);
      final owner = await txn.readRestoreTransactionId(namespace);
      // 无标记即未发布或已经撤销；不能据此覆盖当前分区。
      if (owner == null) return;
      _checkRestoreOwner(owner, transactionId);
      _checkRestoreSnapshot(
        namespace,
        await txn.readNamespace(namespace),
        published,
      );
      await txn.replaceNamespace(namespace, [
        for (final item in previous) item.row,
      ]);
      await txn.forgetRestoreNamespace(namespace, transactionId);
    });
  }

  Future<void> forgetRestoreNamespace(
    String namespace,
    String transactionId,
  ) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(transactionId);
    if (_hasDatabase != null && !await _hasDatabase()) return;
    await _run<void>((transaction) async {
      final txn = _restoreTransaction(transaction);
      final owner = await txn.readRestoreTransactionId(namespace);
      if (owner == null) return;
      _checkRestoreOwner(owner, transactionId);
      await txn.forgetRestoreNamespace(namespace, transactionId);
    });
  }
}

typedef _RestoreSnapshotRow = ({
  SqliteDocumentRow row,
  String canonicalDocument,
});

SqliteRestoreDocumentTransaction _restoreTransaction(
  SqliteDocumentTransaction transaction,
) {
  if (transaction is SqliteRestoreDocumentTransaction) return transaction;
  throw const SqliteStoreException(
    SqliteStoreIssue.unavailable,
    'SQLite driver does not support recoverable namespace restores',
  );
}

List<_RestoreSnapshotRow> _encodeRestoreSnapshot(
  String namespace,
  List<SqliteRecord> records,
) {
  if (records.length > sqliteNamespaceSnapshotLimit) {
    throw const SqliteStoreException(
      SqliteStoreIssue.invalidInput,
      'SQLite namespace snapshot is too large',
    );
  }
  final keys = <String>{};
  final rows = <_RestoreSnapshotRow>[];
  for (final record in records) {
    checkSqliteKey(record.key);
    final encodedDocument = encodeSqliteDocument(record.document);
    if (record.namespace != namespace ||
        record.revision < 1 ||
        !keys.add(record.key)) {
      throw const SqliteStoreException(
        SqliteStoreIssue.invalidInput,
        'Invalid SQLite namespace snapshot',
      );
    }
    rows.add((
      row: (
        namespace: namespace,
        key: record.key,
        revision: record.revision,
        document: encodedDocument,
        updatedAt: record.updatedAt.microsecondsSinceEpoch,
      ),
      canonicalDocument: _canonicalJson(record.document),
    ));
  }
  return List<_RestoreSnapshotRow>.unmodifiable(rows);
}

void _checkRestoreOwner(String? owner, String transactionId) {
  if (owner != null && owner != transactionId) {
    throw const SqliteStoreException(
      SqliteStoreIssue.conflict,
      'SQLite namespace belongs to another restore transaction',
    );
  }
}

void _checkRestoreSnapshot(
  String namespace,
  List<SqliteRecord> current,
  List<_RestoreSnapshotRow> expected,
) {
  final remaining = {for (final item in expected) item.row.key: item};
  if (current.length != expected.length ||
      remaining.length != expected.length ||
      current.any((record) {
        final item = remaining.remove(record.key);
        return item == null ||
            record.namespace != namespace ||
            item.row.revision != record.revision ||
            item.row.updatedAt != record.updatedAt.microsecondsSinceEpoch ||
            item.canonicalDocument != _canonicalJson(record.document);
      }) ||
      remaining.isNotEmpty) {
    throw const SqliteStoreException(
      SqliteStoreIssue.conflict,
      'SQLite namespace changed during restore',
    );
  }
}

String _canonicalJson(Map<String, Object?> value) =>
    jsonEncode(_canonicalizeJsonValue(value));

Object? _canonicalizeJsonValue(Object? value) {
  if (value is Map) {
    final keys = value.keys.toList(growable: false);
    if (keys.every((key) => key is String)) {
      final sorted = keys.cast<String>().toList(growable: false)..sort();
      return <String, Object?>{
        for (final key in sorted) key: _canonicalizeJsonValue(value[key]),
      };
    }
    return value;
  }
  if (value is List) {
    return [for (final item in value) _canonicalizeJsonValue(item)];
  }
  return value;
}
