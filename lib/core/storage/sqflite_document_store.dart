// 用 sqflite 在应用文档目录实现有界、CAS 提交的结构化文档存储。
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'sqlite_document_store.dart';

final class SqfliteDocumentStore implements SqliteNamespaceStore {
  SqfliteDocumentStore({
    this.fileName = defaultFileName,
    this.documentsDirectory = getApplicationDocumentsDirectory,
    this.singleInstance = true,
  });

  static const defaultFileName = 'nyx.sqlite';
  final String fileName;
  final Future<Directory> Function() documentsDirectory;
  // 备份隔离区使用独立连接，关闭时不能影响界面层持有的连接。
  final bool singleInstance;

  Future<Database>? _opening;
  Database? _database;
  Future<void>? _closing;
  bool _closed = false;

  Future<Database> _open() async {
    final root = await documentsDirectory();
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Unavailable documents directory',
      );
    }
    final path = File.fromUri(root.uri.resolve(fileName)).path;
    return openDatabase(
      path,
      version: 1,
      singleInstance: singleInstance,
      onCreate: (database, version) async {
        await database.execute('''
          CREATE TABLE IF NOT EXISTS nyx_documents (
            namespace TEXT NOT NULL,
            key TEXT NOT NULL,
            revision INTEGER NOT NULL,
            document TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (namespace, key)
          )
        ''');
        await database.execute('''
          CREATE INDEX IF NOT EXISTS nyx_documents_namespace_idx
          ON nyx_documents (namespace, updated_at DESC)
        ''');
      },
    );
  }

  Future<Database> _db() async {
    if (_closed) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite store is closed',
      );
    }
    final existing = _database;
    if (existing != null) return existing;
    final opening = _opening ??= _open();
    final Database database;
    try {
      database = await opening;
    } catch (_) {
      // 暂时不可用的目录或连接不能永久毒化这个存储实例。
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
    if (_closed) {
      // close 拥有连接清理职责，所有等待打开的调用方只拒绝继续操作。
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite store is closed',
      );
    }
    _database = database;
    return database;
  }

  @override
  Future<SqliteRecord?> read(String namespace, String key) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    final database = await _db();
    final rows = await database.query(
      'nyx_documents',
      where: 'namespace = ? AND key = ?',
      whereArgs: [namespace, key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _decode(rows.single);
  }

  @override
  Future<List<SqliteRecord>> list(String namespace, {int limit = 100}) async {
    checkSqliteNamespace(namespace);
    if (limit <= 0 || limit > SqliteDocumentStore.maxListLimit) {
      throw const SqliteStoreException(
        SqliteStoreIssue.invalidInput,
        'Invalid SQLite list limit',
      );
    }
    final database = await _db();
    final rows = await database.query(
      'nyx_documents',
      where: 'namespace = ?',
      whereArgs: [namespace],
      orderBy: 'updated_at DESC, key ASC',
      limit: limit,
    );
    return List<SqliteRecord>.unmodifiable(
      rows.map(_decode).toList(growable: false),
    );
  }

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
    if (expectedRevision != null && expectedRevision <= 0) {
      throw const SqliteStoreException(
        SqliteStoreIssue.invalidInput,
        'Invalid expected revision',
      );
    }
    final encoded = jsonEncode(document);
    final database = await _db();
    return database.transaction<int>((txn) async {
      final rows = await txn.query(
        'nyx_documents',
        columns: ['revision'],
        where: 'namespace = ? AND key = ?',
        whereArgs: [namespace, key],
        limit: 1,
      );
      final current = rows.isEmpty ? null : rows.single['revision'] as int;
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
      final now = DateTime.now().microsecondsSinceEpoch;
      if (current == null) {
        await txn.insert('nyx_documents', {
          'namespace': namespace,
          'key': key,
          'revision': next,
          'document': encoded,
          'updated_at': now,
        });
      } else {
        await txn.update(
          'nyx_documents',
          {'revision': next, 'document': encoded, 'updated_at': now},
          where: 'namespace = ? AND key = ?',
          whereArgs: [namespace, key],
        );
      }
      return next;
    });
  }

  @override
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
    final database = await _db();
    await database.transaction<void>((txn) async {
      final rows = await txn.query(
        'nyx_documents',
        columns: ['revision'],
        where: 'namespace = ? AND key = ?',
        whereArgs: [namespace, key],
        limit: 1,
      );
      if (rows.isEmpty || rows.single['revision'] != expectedRevision) {
        throw const SqliteStoreException(
          SqliteStoreIssue.conflict,
          'SQLite document revision changed',
        );
      }
      await txn.delete(
        'nyx_documents',
        where: 'namespace = ? AND key = ?',
        whereArgs: [namespace, key],
      );
    });
  }

  @override
  Future<List<SqliteRecord>> readNamespace(String namespace) async {
    checkSqliteNamespace(namespace);
    if (_closed) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite store is closed',
      );
    }
    // 尚未使用表格和规则时，空分区备份不应创建数据库。
    if (_database == null && _opening == null) {
      final root = await documentsDirectory();
      final path = File.fromUri(root.uri.resolve(fileName)).path;
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return const [];
      if (type != FileSystemEntityType.file) {
        throw const SqliteStoreException(
          SqliteStoreIssue.unavailable,
          'Invalid SQLite database path',
        );
      }
    }
    final database = await _db();
    return _readNamespace(database, namespace);
  }

  Future<List<SqliteRecord>> _readNamespace(
    DatabaseExecutor database,
    String namespace,
  ) async {
    final rows = await database.query(
      'nyx_documents',
      where: 'namespace = ?',
      whereArgs: [namespace],
      orderBy: 'key ASC',
      limit: 30001,
    );
    if (rows.length > 30000) {
      throw const SqliteStoreException(
        SqliteStoreIssue.invalidInput,
        'SQLite namespace snapshot is too large',
      );
    }
    return List.unmodifiable(rows.map(_decode));
  }

  @override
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
    final encoded = <Map<String, Object?>>[];
    if (records.length > 30000) {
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
      encoded.add({
        'namespace': namespace,
        'key': record.key,
        'revision': record.revision,
        'document': jsonEncode(record.document),
        'updated_at': record.updatedAt.microsecondsSinceEpoch,
      });
    }
    if (encoded.isEmpty && expectedCount == 0 &&
        (await readNamespace(namespace)).isEmpty) {
      return;
    }
    final database = await _db();
    await database.transaction<void>((txn) async {
      final current = await _readNamespace(txn, namespace);
      if (current.length != expectedCount ||
          expected.length != expectedCount ||
          current.any((record) {
            final old = expected[record.key];
            return old == null ||
                old.namespace != namespace ||
                old.revision != record.revision ||
                old.stamp !=
                    record.updatedAt.microsecondsSinceEpoch ||
                old.document != jsonEncode(record.document);
          })) {
        throw const SqliteStoreException(
          SqliteStoreIssue.conflict,
          'SQLite namespace changed during backup publication',
        );
      }
      await txn.delete(
        'nyx_documents',
        where: 'namespace = ?',
        whereArgs: [namespace],
      );
      final batch = txn.batch();
      for (final row in encoded) {
        batch.insert('nyx_documents', row);
      }
      await batch.commit(noResult: true);
    });
  }

  @override
  Future<List<String>> namespaces() async {
    final database = await _db();
    final rows = await database.query(
      'nyx_documents',
      distinct: true,
      columns: ['namespace'],
      orderBy: 'namespace ASC',
    );
    return List<String>.unmodifiable(
      rows.map((row) => row['namespace'] as String).toList(growable: false),
    );
  }

  @override
  Future<void> close() {
    _closed = true;
    return _closing ??= _close();
  }

  Future<void> _close() async {
    Database? database = _database;
    try {
      database ??= await _opening;
    } catch (_) {
      // 打开失败没有可关闭的连接；close 仍然是可重复完成的清理操作。
    } finally {
      _database = null;
      _opening = null;
    }
    await database?.close();
  }

  SqliteRecord _decode(Map<String, Object?> row) {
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
}
