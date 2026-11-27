// 定义结构化文档存储边界：按命名空间、键和修订号读写 JSON 文档。
import 'dart:convert';

/// SQLite 存储的可恢复错误分类。
enum SqliteStoreIssue { invalidInput, conflict, unavailable }

final class SqliteStoreException implements Exception {
  const SqliteStoreException(this.issue, this.message);

  final SqliteStoreIssue issue;
  final String message;

  @override
  String toString() => 'SqliteStoreException(${issue.name}, $message)';
}

/// 一条已提交的结构化文档及其修订号。
final class SqliteRecord {
  const SqliteRecord({
    required this.namespace,
    required this.key,
    required this.document,
    required this.revision,
    required this.updatedAt,
  });

  final String namespace;
  final String key;
  final Map<String, Object?> document;
  final int revision;
  final DateTime updatedAt;
}

/// 应用内可注入的 SQLite 文档存储；不向业务层暴露 sqflite 类型。
abstract interface class SqliteDocumentStore {
  static const maxNamespaceLength = 64;
  static const maxKeyLength = 160;
  static const maxDocumentBytes = 1024 * 1024;
  static const maxListLimit = 1000;

  Future<SqliteRecord?> read(String namespace, String key);

  Future<List<SqliteRecord>> list(String namespace, {int limit = 100});

  /// [expectedRevision] 为 null 时只允许新建；更新必须提供当前修订号。
  /// 返回提交后的新修订号。
  Future<int> write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
  });

  Future<void> delete({
    required String namespace,
    required String key,
    required int expectedRevision,
  });

  Future<List<String>> namespaces();

  Future<void> close();
}

/// 备份需要完整快照和整分区事务；独立接口避免改变普通文档存储的契约。
abstract interface class SqliteNamespaceStore implements SqliteDocumentStore {
  /// 超过上限时必须失败，不能返回被截断的快照。
  Future<List<SqliteRecord>> readNamespace(String namespace);

  /// 在同一事务中核对完整旧快照并替换，保留备份中的修订号与时间。
  Future<void> replaceNamespace(
    String namespace,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  });
}

final _namespace = RegExp(r'^[a-z][a-z0-9_.-]{0,63}$');
final _key = RegExp(r'^[A-Za-z0-9_.:-]{1,160}$');

void checkSqliteNamespace(String value) {
  if (!_namespace.hasMatch(value)) {
    throw const SqliteStoreException(
      SqliteStoreIssue.invalidInput,
      'Invalid SQLite namespace',
    );
  }
}

void checkSqliteKey(String value) {
  if (!_key.hasMatch(value)) {
    throw const SqliteStoreException(
      SqliteStoreIssue.invalidInput,
      'Invalid SQLite key',
    );
  }
}

void checkSqliteDocument(Map<String, Object?> value) {
  final bytes = utf8.encode(jsonEncode(value));
  if (bytes.isEmpty || bytes.length > SqliteDocumentStore.maxDocumentBytes) {
    throw const SqliteStoreException(
      SqliteStoreIssue.invalidInput,
      'Invalid SQLite document size',
    );
  }
}
