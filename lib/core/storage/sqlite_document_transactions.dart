// 集中处理 SQLite 文档的修订校验和分区替换事务，不依赖具体数据库驱动。
import 'dart:convert';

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

final class SqliteDocumentTransactions {
  /// `readNamespace` 使用存储的普通读取路径，在数据库不存在时不创建它。
  SqliteDocumentTransactions({
    required SqliteDocumentTransactionRunner run,
    required Future<List<SqliteRecord>> Function(String) readNamespace,
  }) : _run = run,
       _readNamespace = readNamespace;

  final SqliteDocumentTransactionRunner _run;
  final Future<List<SqliteRecord>> Function(String) _readNamespace;

  Future<int> write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
  }) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    checkSqliteDocument(document);
    if (expectedRevision != null && expectedRevision <= 0) {
      throw const SqliteStoreException(
        SqliteStoreIssue.invalidInput,
        'Invalid expected revision',
      );
    }
    final encoded = jsonEncode(document);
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
      final next = (current ?? 0) + 1;
      await txn.writeDocument((
        namespace: namespace,
        key: key,
        revision: next,
        document: encoded,
        updatedAt: DateTime.now().microsecondsSinceEpoch,
      ), insert: current == null);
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

  Future<void> replaceNamespace(
    String namespace,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) async {
    checkSqliteNamespace(namespace);
    // 在第一次等待之前冻结比较基线，避免调用方改动 CAS 的期望快照。
    final expected = {
      for (final record in expectedRecords)
        record.key: (
          namespace: record.namespace,
          revision: record.revision,
          stamp: record.updatedAt.microsecondsSinceEpoch,
          document: jsonEncode(record.document),
        ),
    };
    final expectedCount = expectedRecords.length;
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
      checkSqliteDocument(record.document);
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
        document: jsonEncode(record.document),
        updatedAt: record.updatedAt.microsecondsSinceEpoch,
      ));
    }
    // 空分区的空快照仍走存储的无建库读取路径。
    if (encoded.isEmpty &&
        expectedCount == 0 &&
        (await _readNamespace(namespace)).isEmpty) {
      return;
    }
    await _run<void>((txn) async {
      final current = await txn.readNamespace(namespace);
      if (current.length != expectedCount ||
          expected.length != expectedCount ||
          current.any((record) {
            final old = expected[record.key];
            return old == null ||
                old.namespace != namespace ||
                old.revision != record.revision ||
                old.stamp != record.updatedAt.microsecondsSinceEpoch ||
                old.document != jsonEncode(record.document);
          })) {
        throw const SqliteStoreException(
          SqliteStoreIssue.conflict,
          'SQLite namespace changed during backup publication',
        );
      }
      await txn.replaceNamespace(namespace, encoded);
    });
  }
}
