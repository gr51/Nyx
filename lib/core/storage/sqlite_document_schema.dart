// 共享两种 SQLite 驱动使用的数据库文件、表结构和只读记录映射。
import 'dart:convert';

import 'sqlite_document_store.dart';

const sqliteDocumentFileName = 'nyx.sqlite';
const sqliteDocumentSchemaVersion = 1;

const sqliteCreateDocumentsTable = '''
  CREATE TABLE IF NOT EXISTS nyx_documents (
    namespace TEXT NOT NULL,
    key TEXT NOT NULL,
    revision INTEGER NOT NULL,
    document TEXT NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (namespace, key)
  )
''';

const sqliteCreateNamespaceIndex = '''
  CREATE INDEX IF NOT EXISTS nyx_documents_namespace_idx
  ON nyx_documents (namespace, updated_at DESC)
''';

/// 恢复所有权独立于 v1 文档表；可写 Drift 连接每次打开时幂等补表。
/// 只读快照不执行此语句；旧版数据库无需提升 user_version。
const sqliteCreateRestoreNamespacesTable = '''
  CREATE TABLE IF NOT EXISTS nyx_restore_namespaces (
    namespace TEXT NOT NULL PRIMARY KEY,
    transaction_id TEXT NOT NULL
  )
''';

SqliteRecord decodeSqliteDocumentRow(Map<String, Object?> row) {
  final Object? decoded;
  try {
    decoded = jsonDecode(row['document'] as String);
  } on Object {
    throw const SqliteStoreException(
      SqliteStoreIssue.unavailable,
      'Corrupt SQLite document',
    );
  }
  if (decoded is! Map<String, Object?>) {
    throw const SqliteStoreException(
      SqliteStoreIssue.unavailable,
      'Corrupt SQLite document',
    );
  }
  return SqliteRecord(
    namespace: row['namespace'] as String,
    key: row['key'] as String,
    document: _freeze(decoded),
    revision: row['revision'] as int,
    updatedAt: DateTime.fromMicrosecondsSinceEpoch(row['updated_at'] as int),
  );
}

Map<String, Object?> _freeze(Map<String, Object?> value) =>
    Map<String, Object?>.unmodifiable(
      value.map((key, item) => MapEntry(key, _freezeValue(item))),
    );

Object? _freezeValue(Object? value) => switch (value) {
  Map<String, Object?> map => _freeze(map),
  List<Object?> list => List<Object?>.unmodifiable(
    list.map(_freezeValue).toList(growable: false),
  ),
  _ => value,
};
