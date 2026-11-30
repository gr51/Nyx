// 以 Drift 后台连接和 WAL 承接既有文档表，保留修订事务与连接关闭所有权。
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'sqlite_document_batch.dart';
import 'sqlite_document_schema.dart';
import 'sqlite_document_store.dart';
import 'sqlite_document_transactions.dart';

final class DriftDocumentStore
    implements
        SqliteRecoverableNamespaceStore,
        SqliteGuardedDocumentStore,
        SqliteAtomicBatchStore {
  DriftDocumentStore({
    this.fileName = sqliteDocumentFileName,
    this.documentsDirectory = getApplicationDocumentsDirectory,
  }) : _snapshotFile = null;

  factory DriftDocumentStore.snapshot(File snapshot) =>
      DriftDocumentStore._snapshot(snapshot.absolute);

  DriftDocumentStore._snapshot(File snapshot)
    : _snapshotFile = snapshot,
      fileName = snapshot.uri.pathSegments.last,
      documentsDirectory = (() async => snapshot.parent);

  final String fileName;
  final Future<Directory> Function() documentsDirectory;
  final File? _snapshotFile;
  Future<_DocumentDatabase>? _opening;
  _DocumentDatabase? _database;
  Future<void>? _closing;
  bool _closed = false;

  late final _transactions = SqliteDocumentTransactions(
    run: _runTransaction,
    readNamespace: readNamespace,
  );

  Future<_DocumentDatabase> _open() async {
    final snapshot = _snapshotFile;
    final executor = snapshot == null
        ? await _openLiveExecutor()
        : await _openSnapshotExecutor(snapshot);
    final database = _DocumentDatabase(executor);
    try {
      // 在移交连接前等待真实打开及版本检查；失败允许下次重试。
      final version = await database
          .customSelect('PRAGMA user_version')
          .getSingle();
      if (snapshot != null &&
          version.read<int>('user_version') != sqliteDocumentSchemaVersion) {
        throw const SqliteStoreException(
          SqliteStoreIssue.unavailable,
          'Unsupported SQLite snapshot schema',
        );
      }
      if (snapshot == null) {
        // 新库和既有 v1 库都在移交可写连接前补齐恢复元数据；
        // 不提升文档表版本，也不触碰只读快照的结构。
        await database.customStatement(sqliteCreateRestoreNamespacesTable);
      }
      return database;
    } catch (_) {
      await database.close();
      rethrow;
    }
  }

  Future<QueryExecutor> _openLiveExecutor() async {
    final root = await documentsDirectory();
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Unavailable documents directory',
      );
    }
    return NativeDatabase.createInBackground(
      File.fromUri(root.uri.resolve(fileName)),
      readPool: 0,
      setup: (database) {
        database.execute('PRAGMA busy_timeout = 5000');
        database.execute('PRAGMA journal_mode = WAL');
      },
    );
  }

  Future<QueryExecutor> _openSnapshotExecutor(File snapshot) async {
    if (await FileSystemEntity.type(snapshot.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Unavailable SQLite snapshot file',
      );
    }
    // 快照在备份隔离区读取，不启用 WAL 或迁移，也不允许修改快照。
    final connection = sqlite.sqlite3.open(
      snapshot.path,
      mode: sqlite.OpenMode.readOnly,
    );
    try {
      return NativeDatabase.opened(connection, enableMigrations: false);
    } catch (_) {
      // 构造失败时 Drift 尚未接管原生连接。
      connection.close();
      rethrow;
    }
  }

  Future<_DocumentDatabase> _db() async {
    if (_closed) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite store is closed',
      );
    }
    final existing = _database;
    if (existing != null) return existing;
    final opening = _opening ??= Future<_DocumentDatabase>.microtask(_open);
    final _DocumentDatabase database;
    try {
      database = await opening;
    } catch (_) {
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
    if (_closed) {
      // close 独占清理打开中的连接；等待方不能再操作或重复关闭。
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite store is closed',
      );
    }
    _database = database;
    return database;
  }

  Future<T> _runTransaction<T>(
    Future<T> Function(SqliteDocumentTransaction) action,
  ) async {
    final database = await _db();
    return database.transaction(
      () => action(_DriftDocumentTransaction(database)),
    );
  }

  @override
  Future<SqliteRecord?> read(String namespace, String key) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    final database = await _db();
    final rows = await database.customSelect(
      'SELECT namespace, key, revision, document, updated_at '
      'FROM nyx_documents WHERE namespace = ? AND key = ? LIMIT 1',
      variables: [Variable.withString(namespace), Variable.withString(key)],
    ).get();
    return rows.isEmpty ? null : decodeSqliteDocumentRow(rows.single.data);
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
    final rows = await database.customSelect(
      'SELECT namespace, key, revision, document, updated_at '
      'FROM nyx_documents WHERE namespace = ? '
      'ORDER BY updated_at DESC, key ASC LIMIT ?',
      variables: [Variable.withString(namespace), Variable.withInt(limit)],
    ).get();
    return List<SqliteRecord>.unmodifiable(
      rows.map((row) => decodeSqliteDocumentRow(row.data)),
    );
  }

  @override
  Future<int> write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
  }) => _transactions.write(
    namespace: namespace,
    key: key,
    document: document,
    expectedRevision: expectedRevision,
  );

  @override
  Future<int> writeGuarded({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
    required bool Function() canPublish,
  }) => _transactions.write(
    namespace: namespace,
    key: key,
    document: document,
    expectedRevision: expectedRevision,
    canPublish: canPublish,
  );

  @override
  Future<void> delete({
    required String namespace,
    required String key,
    required int expectedRevision,
  }) => _transactions.delete(
    namespace: namespace,
    key: key,
    expectedRevision: expectedRevision,
  );

  @override
  Future<void> applyDocumentBatch({
    required List<SqliteDocumentExpectation> expected,
    required List<SqliteRecord> upserts,
    required List<SqliteDocumentKey> deletes,
    bool Function()? canPublish,
  }) => _transactions.applyDocumentBatch(
    expected: expected,
    upserts: upserts,
    deletes: deletes,
    canPublish: canPublish,
  );

  @override
  Future<List<SqliteRecord>> readNamespace(String namespace) async {
    checkSqliteNamespace(namespace);
    if (_closed) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite store is closed',
      );
    }
    // 空分区备份沿用旧驱动语义，不为未使用的结构化数据创建库。
    if (_snapshotFile == null &&
        _database == null &&
        _opening == null &&
        !await _liveDatabaseExists()) {
      return const [];
    }
    return _readNamespace(await _db(), namespace);
  }

  Future<bool> _liveDatabaseExists() async {
    final root = await documentsDirectory();
    final path = File.fromUri(root.uri.resolve(fileName)).path;
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.file) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Invalid SQLite database path',
      );
    }
    return true;
  }

  @override
  Future<void> replaceNamespace(
    String namespace,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) => _transactions.replaceNamespace(
    namespace,
    records,
    expectedRecords: expectedRecords,
  );

  @override
  Future<String?> restoreNamespaceTransaction(String namespace) async {
    checkSqliteNamespace(namespace);
    if (_closed) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite store is closed',
      );
    }
    // 与空分区读取一致：仅查询恢复状态不为未使用的主库建文件。
    if (_snapshotFile == null &&
        _database == null &&
        _opening == null &&
        !await _liveDatabaseExists()) {
      return null;
    }
    final database = await _db();
    if (_snapshotFile != null) {
      // 旧版只读快照可以没有恢复元表，查询不能触发建表或迁移。
      final tables = await database.customSelect(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' "
        "AND name = 'nyx_restore_namespaces' LIMIT 1",
      ).get();
      if (tables.isEmpty) return null;
    }
    return _readRestoreTransactionId(database, namespace);
  }

  @override
  Future<void> publishRestoreNamespace(
    String namespace,
    String transactionId,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) => _transactions.publishRestoreNamespace(
    namespace,
    transactionId,
    records,
    expectedRecords: expectedRecords,
  );

  @override
  Future<void> rollbackRestoreNamespace(
    String namespace,
    String transactionId,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) => _transactions.rollbackRestoreNamespace(
    namespace,
    transactionId,
    records,
    expectedRecords: expectedRecords,
  );

  @override
  Future<void> forgetRestoreNamespace(
    String namespace,
    String transactionId,
  ) => _transactions.forgetRestoreNamespace(namespace, transactionId);

  @override
  Future<List<String>> namespaces() async {
    final database = await _db();
    final rows = await database.customSelect(
      'SELECT DISTINCT namespace FROM nyx_documents ORDER BY namespace ASC',
    ).get();
    return List<String>.unmodifiable(
      rows.map((row) => row.data['namespace'] as String),
    );
  }

  /// 供驱动内部使用，不属于文档分区协议；须在事务外调用。
  /// [privateStagingRoot] 须为应用独占的本地目录；成功后由调用方清理生成的子目录。
  Future<File?> exportSnapshot(Directory privateStagingRoot) async {
    if (_closed || _snapshotFile != null) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite store cannot export a snapshot',
      );
    }
    if (!await _liveDatabaseExists()) return null;
    final root = privateStagingRoot.absolute;
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const SqliteStoreException(
        SqliteStoreIssue.invalidInput,
        'Invalid SQLite snapshot staging directory',
      );
    }
    final staging = await root.createTemp('.sqlite-snapshot-');
    final snapshot = File.fromUri(staging.uri.resolve('snapshot.sqlite'));
    try {
      final database = await _db();
      // 仅独占 Drift 连接，不开启事务；SQLite 生成含已提交 WAL 内容的整库快照。
      await database.exclusively(
        () => database.customStatement(
          'VACUUM INTO ?',
          [snapshot.path],
        ),
      );
      return snapshot;
    } catch (_) {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // 不返回不完整文件，也不让清理失败掩盖原始错误。
      }
      rethrow;
    }
  }

  @override
  Future<void> close() {
    _closed = true;
    // 首次、并发和成功后的调用共享同一 Future；微任务避免赋值前开始清理。
    return _closing ??= Future<void>.microtask(_close).then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        // 清理失败时保留连接并允许重试；成功前不能删除快照目录。
        _closing = null;
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
  }

  Future<void> _close() async {
    var database = _database;
    if (database == null) {
      final opening = _opening;
      if (opening != null) {
        try {
          database = await opening;
        } catch (_) {
          // 打开失败已在 _open 释放连接。
        }
      }
    }
    await database?.close();
    _database = null;
    _opening = null;
  }
}

// 外部格式继续使用手写 codec；此处只承载已有 v1 表，不生成格式 DTO。
final class _DocumentDatabase extends GeneratedDatabase {
  _DocumentDatabase(super.executor);

  @override
  int get schemaVersion => sqliteDocumentSchemaVersion;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement(sqliteCreateDocumentsTable);
      await customStatement(sqliteCreateNamespaceIndex);
    },
  );
}

Future<String?> _readRestoreTransactionId(
  _DocumentDatabase database,
  String namespace,
) async {
  final rows = await database.customSelect(
    'SELECT transaction_id FROM nyx_restore_namespaces WHERE namespace = ?',
    variables: [Variable.withString(namespace)],
  ).get();
  return rows.isEmpty ? null : rows.single.read<String>('transaction_id');
}

final class _DriftDocumentTransaction implements SqliteRestoreDocumentTransaction {
  const _DriftDocumentTransaction(this.database);

  final _DocumentDatabase database;

  @override
  Future<String?> readRestoreTransactionId(String namespace) =>
      _readRestoreTransactionId(database, namespace);

  @override
  Future<void> markRestoreNamespace(
    String namespace,
    String transactionId,
  ) async {
    // 不使用 REPLACE，已有其它事务的所有权不能被覆盖。
    await database.customInsert(
      'INSERT INTO nyx_restore_namespaces (namespace, transaction_id) '
      'VALUES (?, ?)',
      variables: [
        Variable.withString(namespace),
        Variable.withString(transactionId),
      ],
    );
  }

  @override
  Future<void> forgetRestoreNamespace(
    String namespace,
    String transactionId,
  ) async {
    await database.customUpdate(
      'DELETE FROM nyx_restore_namespaces '
      'WHERE namespace = ? AND transaction_id = ?',
      variables: [
        Variable.withString(namespace),
        Variable.withString(transactionId),
      ],
    );
  }

  @override
  Future<int?> readRevision(String namespace, String key) async {
    final rows = await database.customSelect(
      'SELECT revision FROM nyx_documents WHERE namespace = ? AND key = ? LIMIT 1',
      variables: [Variable.withString(namespace), Variable.withString(key)],
    ).get();
    return rows.isEmpty ? null : rows.single.data['revision'] as int;
  }

  @override
  Future<bool> matchesRevision(String namespace, String key, int revision) async =>
      await readRevision(namespace, key) == revision;

  @override
  Future<void> writeDocument(SqliteDocumentRow row, {required bool insert}) async {
    if (insert) {
      await database.customInsert(
        'INSERT INTO nyx_documents '
        '(namespace, key, revision, document, updated_at) VALUES (?, ?, ?, ?, ?)',
        variables: _variables(row),
      );
      return;
    }
    await database.customUpdate(
      'UPDATE nyx_documents SET revision = ?, document = ?, updated_at = ? '
      'WHERE namespace = ? AND key = ?',
      variables: [
        Variable.withInt(row.revision),
        Variable.withString(row.document),
        Variable.withInt(row.updatedAt),
        Variable.withString(row.namespace),
        Variable.withString(row.key),
      ],
    );
  }

  @override
  Future<void> deleteDocument(String namespace, String key) async {
    await database.customUpdate(
      'DELETE FROM nyx_documents WHERE namespace = ? AND key = ?',
      variables: [Variable.withString(namespace), Variable.withString(key)],
    );
  }

  @override
  Future<List<SqliteRecord>> readNamespace(String namespace) =>
      _readNamespace(database, namespace);

  @override
  Future<void> replaceNamespace(
    String namespace,
    List<SqliteDocumentRow> rows,
  ) async {
    await database.customUpdate(
      'DELETE FROM nyx_documents WHERE namespace = ?',
      variables: [Variable.withString(namespace)],
    );
    // 同一事务批量绑定，避免每行一次跨 isolate 往返。
    await database.batch((batch) {
      for (final row in rows) {
        batch.customStatement(
          'INSERT INTO nyx_documents '
          '(namespace, key, revision, document, updated_at) VALUES (?, ?, ?, ?, ?)',
          [row.namespace, row.key, row.revision, row.document, row.updatedAt],
        );
      }
    });
  }

  List<Variable<Object>> _variables(SqliteDocumentRow row) => [
    Variable.withString(row.namespace),
    Variable.withString(row.key),
    Variable.withInt(row.revision),
    Variable.withString(row.document),
    Variable.withInt(row.updatedAt),
  ];
}

Future<List<SqliteRecord>> _readNamespace(
  _DocumentDatabase database,
  String namespace,
) async {
  final rows = await database.customSelect(
    'SELECT namespace, key, revision, document, updated_at '
    'FROM nyx_documents WHERE namespace = ? ORDER BY key ASC LIMIT ?',
    variables: [
      Variable.withString(namespace),
      Variable.withInt(sqliteNamespaceSnapshotLimit + 1),
    ],
  ).get();
  if (rows.length > sqliteNamespaceSnapshotLimit) {
    throw const SqliteStoreException(
      SqliteStoreIssue.invalidInput,
      'SQLite namespace snapshot is too large',
    );
  }
  return List<SqliteRecord>.unmodifiable(
    rows.map((row) => decodeSqliteDocumentRow(row.data)),
  );
}
