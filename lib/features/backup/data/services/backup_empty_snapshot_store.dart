// 为备份时尚不存在的数据库固定空只读视图，避免随后创建的活动库混入快照。
import 'package:nyx/core/storage/sqlite_document_store.dart';

final class BackupEmptySnapshotStore implements SqliteNamespaceStore {
  bool _closed = false;

  void _checkOpen() {
    if (_closed) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite snapshot store is closed',
      );
    }
  }

  @override
  Future<SqliteRecord?> read(String namespace, String key) async {
    _checkOpen();
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    return null;
  }

  @override
  Future<List<SqliteRecord>> list(
    String namespace, {
    int limit = 100,
  }) async {
    _checkOpen();
    checkSqliteNamespace(namespace);
    if (limit <= 0 || limit > SqliteDocumentStore.maxListLimit) {
      throw const SqliteStoreException(
        SqliteStoreIssue.invalidInput,
        'Invalid SQLite list limit',
      );
    }
    return const [];
  }

  @override
  Future<List<SqliteRecord>> readNamespace(String namespace) async {
    _checkOpen();
    checkSqliteNamespace(namespace);
    return const [];
  }

  @override
  Future<List<String>> namespaces() async {
    _checkOpen();
    return const [];
  }

  @override
  Future<int> write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
  }) async => _readOnly();

  @override
  Future<void> delete({
    required String namespace,
    required String key,
    required int expectedRevision,
  }) async => _readOnly();

  @override
  Future<void> replaceNamespace(
    String namespace,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) async => _readOnly();

  Never _readOnly() => throw const SqliteStoreException(
    SqliteStoreIssue.unavailable,
    'SQLite snapshot store is read-only',
  );

  @override
  Future<void> close() async {
    _closed = true;
  }
}
