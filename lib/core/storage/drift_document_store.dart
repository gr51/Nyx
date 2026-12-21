// 以 Drift 后台连接和 WAL 承接既有文档表，保留修订事务与连接关闭所有权。
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'sqlite_document_batch.dart';
import 'sqlite_document_schema.dart';
import 'sqlite_document_store.dart';
import 'sqlite_document_transactions.dart';
import 'sqlite_driver_store.dart';

// 同一文件在当前 isolate 内只创建一个 Drift 数据库；每个 store 独立持有租约。
final class _SharedDocumentDatabasePool {
  final _entries = <String, _SharedDocumentDatabaseEntry>{};

  Future<_SharedDocumentDatabaseLease> acquire(
    String key,
    Future<_DocumentDatabase> Function() open,
  ) async {
    while (true) {
      final existing = _entries[key];
      if (existing != null) {
        if (existing.retiring) {
          // 不复用已经开始关闭（包括关闭失败）的数据库。
          await _closeEntry(key, existing);
          continue;
        }
        existing.owners += 1;
        final database = await existing.opening;
        return _SharedDocumentDatabaseLease._(this, key, existing, database);
      }

      final entry = _SharedDocumentDatabaseEntry(open());
      _entries[key] = entry;
      try {
        final database = await entry.opening;
        return _SharedDocumentDatabaseLease._(this, key, entry, database);
      } catch (_) {
        if (identical(_entries[key], entry)) _entries.remove(key);
        rethrow;
      }
    }
  }

  Future<void> release(String key, _SharedDocumentDatabaseEntry entry) {
    if (entry.owners <= 0) return Future<void>.value();
    if (entry.owners > 1) {
      entry.owners -= 1;
      return Future<void>.value();
    }
    entry.retiring = true;
    return _closeEntry(key, entry);
  }

  Future<void> _closeEntry(String key, _SharedDocumentDatabaseEntry entry) {
    final active = entry.closing;
    if (active != null) return active;
    // 延后执行，确保并发释放和重新打开观察到同一关闭 Future。
    return entry.closing =
        Future<void>.microtask(() async {
          final database = await entry.opening;
          await database.close();
          entry.owners = 0;
          if (identical(_entries[key], entry)) _entries.remove(key);
        }).then<void>(
          (_) {},
          onError: (Object error, StackTrace stackTrace) {
            // 保留最后一份租约供重试，不能把清理失败当作成功释放。
            entry.closing = null;
            Error.throwWithStackTrace(error, stackTrace);
          },
        );
  }
}

final class _SharedDocumentDatabaseEntry {
  _SharedDocumentDatabaseEntry(this.opening);

  final Future<_DocumentDatabase> opening;
  Future<void>? closing;
  int owners = 1;
  bool retiring = false;
}

final class _SharedDocumentDatabaseLease {
  _SharedDocumentDatabaseLease._(
    this._pool,
    this._key,
    this._entry,
    this.database,
  );

  final _SharedDocumentDatabasePool _pool;
  final String _key;
  final _SharedDocumentDatabaseEntry _entry;
  final _DocumentDatabase database;
  Future<void>? _releaseAttempt;
  bool _released = false;

  Future<void> release() {
    if (_released) return Future<void>.value();
    final active = _releaseAttempt;
    if (active != null) return active;
    final attempt = _pool.release(_key, _entry);
    final completion = attempt.then<void>(
      (_) {
        _released = true;
      },
      onError: (Object error, StackTrace stackTrace) {
        _releaseAttempt = null;
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
    _releaseAttempt = completion;
    return completion;
  }
}

String _sharedDatabaseKey(File file, {required bool readOnly}) {
  var path = file.absolute.uri.normalizePath().toFilePath();
  if (Platform.isWindows) path = path.toLowerCase();
  return '${readOnly ? 'read' : 'write'}:$path';
}

final _SharedDocumentDatabasePool _sharedDocumentDatabasePool =
    _SharedDocumentDatabasePool();

final class DriftDocumentStore
    implements
        SqliteRecoverableNamespaceStore,
        SqliteGuardedDocumentStore,
        SqliteAtomicBatchStore,
        SqliteDriverStore {
  DriftDocumentStore({
    this.fileName = sqliteDocumentFileName,
    required this.documentsDirectory,
  }) : _snapshotFile = null {
    _checkLiveFileName(fileName);
  }

  factory DriftDocumentStore.snapshot(File snapshot) =>
      DriftDocumentStore._snapshot(snapshot.absolute);

  DriftDocumentStore._snapshot(File snapshot)
    : _snapshotFile = snapshot,
      fileName = snapshot.uri.pathSegments.isEmpty
          ? ''
          : snapshot.uri.pathSegments.last,
      documentsDirectory = (() async => snapshot.parent);

  final String fileName;
  final Future<Directory> Function() documentsDirectory;
  final File? _snapshotFile;
  Future<_SharedDocumentDatabaseLease>? _opening;
  _SharedDocumentDatabaseLease? _database;
  Future<void>? _closing;
  bool _closed = false;
  int _activeOperations = 0;
  Completer<void>? _drained;

  late final _transactions = SqliteDocumentTransactions(
    run: _runTransaction,
    readNamespace: readNamespace,
    hasDatabase: _hasLiveDatabase,
  );

  static void _setupLiveDatabase(sqlite.Database database) {
    database.execute('PRAGMA busy_timeout = 5000');
    database.execute('PRAGMA journal_mode = WAL');
  }

  void _requireOpen() {
    if (_closed) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite store is closed',
      );
    }
  }

  void _requireWritable() {
    _requireOpen();
    if (_snapshotFile != null) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite snapshot store is read-only',
      );
    }
  }

  Future<T> _useDatabase<T>(
    Future<T> Function(_DocumentDatabase database) action,
  ) async {
    _requireOpen();
    _activeOperations += 1;
    try {
      final database = await _db();
      _requireOpen();
      return await action(database);
    } finally {
      _activeOperations -= 1;
      if (_activeOperations == 0) {
        final drained = _drained;
        _drained = null;
        drained?.complete();
      }
    }
  }

  Future<_SharedDocumentDatabaseLease> _open() async {
    _requireOpen();
    final snapshot = _snapshotFile;
    if (snapshot != null) {
      final snapshotPath = snapshot.absolute;
      return _sharedDocumentDatabasePool.acquire(
        _sharedDatabaseKey(snapshotPath, readOnly: true),
        () async {
          final snapshotConnection = await _openSnapshotConnection(
            snapshotPath,
          );
          _DocumentDatabase? database;
          try {
            database = _SnapshotDocumentDatabase(
              NativeDatabase.opened(
                snapshotConnection,
                enableMigrations: false,
              ),
            );
            // 验证只读快照后才交由 lease 管理关闭。
            final version = await database
                .customSelect('PRAGMA user_version')
                .getSingle();
            if (version.read<int>('user_version') !=
                sqliteDocumentSchemaVersion) {
              throw const SqliteStoreException(
                SqliteStoreIssue.unavailable,
                'Unsupported SQLite snapshot schema',
              );
            }
            final tables = await database
                .customSelect(
                  "SELECT 1 FROM sqlite_master WHERE type = 'table' "
                  "AND name = 'nyx_documents' LIMIT 1",
                )
                .get();
            if (tables.isEmpty) {
              throw const SqliteStoreException(
                SqliteStoreIssue.unavailable,
                'Missing SQLite snapshot documents table',
              );
            }
            return database;
          } catch (error) {
            try {
              if (database == null) {
                snapshotConnection.close();
              } else {
                await database.close();
              }
            } catch (_) {
              try {
                snapshotConnection.close();
              } catch (_) {
                // 保留打开校验的原始错误，关闭失败由后续 lease 重试承担。
              }
            }
            if (error is sqlite.SqliteException) {
              throw SqliteStoreException(
                SqliteStoreIssue.unavailable,
                'Unavailable SQLite snapshot: ${error.message}',
              );
            }
            rethrow;
          }
        },
      );
    }

    final file = (await _resolveLiveDatabaseFile()).absolute;
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Invalid SQLite database path',
      );
    }
    _requireOpen();
    return _sharedDocumentDatabasePool.acquire(
      _sharedDatabaseKey(file, readOnly: false),
      () async {
        final database = _DocumentDatabase(
          NativeDatabase.createInBackground(
            file,
            readPool: 0,
            setup: _setupLiveDatabase,
          ),
        );
        try {
          // 新库和既有 v1 库都在移交可写连接前补齐恢复元数据；
          // 不提升文档表版本，也不触碰只读快照的结构。
          await database.customSelect('PRAGMA user_version').getSingle();
          await database.customStatement(sqliteCreateRestoreNamespacesTable);
          return database;
        } catch (_) {
          await database.close();
          rethrow;
        }
      },
    );
  }

  Future<File> _resolveLiveDatabaseFile() async {
    final root = await documentsDirectory();
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Unavailable documents directory',
      );
    }
    return File.fromUri(root.uri.resolve(fileName));
  }

  Future<sqlite.Database> _openSnapshotConnection(File snapshot) async {
    if (await FileSystemEntity.type(snapshot.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Unavailable SQLite snapshot file',
      );
    }
    _requireOpen();
    // 快照在备份隔离区读取，不启用 WAL 或迁移，也不允许修改快照。
    final sqlite.Database connection;
    try {
      connection = sqlite.sqlite3.open(
        snapshot.path,
        mode: sqlite.OpenMode.readOnly,
      );
    } on sqlite.SqliteException catch (error) {
      throw SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Unavailable SQLite snapshot: ${error.message}',
      );
    }
    try {
      connection.execute('PRAGMA query_only = ON');
      return connection;
    } on sqlite.SqliteException catch (error) {
      connection.close();
      throw SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Unavailable SQLite snapshot: ${error.message}',
      );
    } catch (_) {
      connection.close();
      rethrow;
    }
  }

  Future<_DocumentDatabase> _db() async {
    _requireOpen();
    final existing = _database;
    if (existing != null) return existing.database;
    final opening = _opening ??= Future<_SharedDocumentDatabaseLease>.microtask(
      _open,
    );
    late final _SharedDocumentDatabaseLease lease;
    try {
      lease = await opening;
    } catch (_) {
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
    _database = lease;
    if (identical(_opening, opening)) _opening = null;
    // close 独占清理打开中的连接；等待方不能再操作或重复关闭。
    _requireOpen();
    return lease.database;
  }

  Future<T> _runTransaction<T>(
    Future<T> Function(SqliteDocumentTransaction) action,
  ) => _useDatabase(
    (database) =>
        database.transaction(() => action(_DriftDocumentTransaction(database))),
  );

  @override
  Future<SqliteRecord?> read(String namespace, String key) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    return _useDatabase((database) async {
      final rows = await database
          .customSelect(
            'SELECT namespace, key, revision, document, updated_at '
            'FROM nyx_documents WHERE namespace = ? AND key = ? LIMIT 1',
            variables: [
              Variable.withString(namespace),
              Variable.withString(key),
            ],
          )
          .get();
      return rows.isEmpty ? null : decodeSqliteDocumentRow(rows.single.data);
    });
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
    return _useDatabase((database) async {
      final rows = await database
          .customSelect(
            'SELECT namespace, key, revision, document, updated_at '
            'FROM nyx_documents WHERE namespace = ? '
            'ORDER BY updated_at DESC, key ASC LIMIT ?',
            variables: [
              Variable.withString(namespace),
              Variable.withInt(limit),
            ],
          )
          .get();
      return List<SqliteRecord>.unmodifiable(
        rows.map((row) => decodeSqliteDocumentRow(row.data)),
      );
    });
  }

  @override
  Future<int> write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
  }) async {
    _requireWritable();
    return _transactions.write(
      namespace: namespace,
      key: key,
      document: document,
      expectedRevision: expectedRevision,
    );
  }

  @override
  Future<int> writeGuarded({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
    required bool Function() canPublish,
  }) async {
    _requireWritable();
    return _transactions.write(
      namespace: namespace,
      key: key,
      document: document,
      expectedRevision: expectedRevision,
      canPublish: canPublish,
    );
  }

  @override
  Future<void> delete({
    required String namespace,
    required String key,
    required int expectedRevision,
  }) async {
    _requireWritable();
    await _transactions.delete(
      namespace: namespace,
      key: key,
      expectedRevision: expectedRevision,
    );
  }

  @override
  Future<void> applyDocumentBatch({
    required List<SqliteDocumentExpectation> expected,
    required List<SqliteRecord> upserts,
    required List<SqliteDocumentKey> deletes,
    bool Function()? canPublish,
  }) async {
    _requireWritable();
    await _transactions.applyDocumentBatch(
      expected: expected,
      upserts: upserts,
      deletes: deletes,
      canPublish: canPublish,
    );
  }

  @override
  Future<List<SqliteRecord>> readNamespace(String namespace) async {
    checkSqliteNamespace(namespace);
    _requireOpen();
    // 空分区备份沿用旧驱动语义，不为未使用的结构化数据创建库。
    if (!await _hasLiveDatabase()) return const [];
    return _useDatabase((database) => _readNamespace(database, namespace));
  }

  Future<bool> _liveDatabaseExists() async {
    final file = await _resolveLiveDatabaseFile();
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.file) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Invalid SQLite database path',
      );
    }
    return true;
  }

  Future<bool> _hasLiveDatabase() async {
    _requireOpen();
    if (_snapshotFile != null) return true;
    if (_database != null || _opening != null) return true;
    final exists = await _liveDatabaseExists();
    _requireOpen();
    return exists;
  }

  @override
  Future<void> replaceNamespace(
    String namespace,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) async {
    _requireWritable();
    await _transactions.replaceNamespace(
      namespace,
      records,
      expectedRecords: expectedRecords,
    );
  }

  @override
  Future<String?> restoreNamespaceTransaction(String namespace) async {
    checkSqliteNamespace(namespace);
    _requireOpen();
    // 与空分区读取一致：仅查询恢复状态不为未使用的主库建文件。
    if (!await _hasLiveDatabase()) return null;
    return _useDatabase((database) async {
      if (_snapshotFile != null) {
        // 旧版只读快照可以没有恢复元表，查询不能触发建表或迁移。
        final tables = await database
            .customSelect(
              "SELECT 1 FROM sqlite_master WHERE type = 'table' "
              "AND name = 'nyx_restore_namespaces' LIMIT 1",
            )
            .get();
        if (tables.isEmpty) return null;
      }
      return _readRestoreTransactionId(database, namespace);
    });
  }

  @override
  Future<void> publishRestoreNamespace(
    String namespace,
    String transactionId,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) async {
    _requireWritable();
    await _transactions.publishRestoreNamespace(
      namespace,
      transactionId,
      records,
      expectedRecords: expectedRecords,
    );
  }

  @override
  Future<void> rollbackRestoreNamespace(
    String namespace,
    String transactionId,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) async {
    _requireWritable();
    await _transactions.rollbackRestoreNamespace(
      namespace,
      transactionId,
      records,
      expectedRecords: expectedRecords,
    );
  }

  @override
  Future<void> forgetRestoreNamespace(
    String namespace,
    String transactionId,
  ) async {
    _requireWritable();
    await _transactions.forgetRestoreNamespace(namespace, transactionId);
  }

  @override
  Future<List<String>> namespaces() async {
    _requireOpen();
    if (!await _hasLiveDatabase()) return const [];
    return _useDatabase((database) async {
      final rows = await database
          .customSelect(
            'SELECT DISTINCT namespace FROM nyx_documents ORDER BY namespace ASC',
          )
          .get();
      return List<String>.unmodifiable(
        rows.map((row) {
          final value = row.data['namespace'];
          if (value is! String) {
            throw const SqliteStoreException(
              SqliteStoreIssue.unavailable,
              'Invalid SQLite namespace metadata',
            );
          }
          return value;
        }),
      );
    });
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
    final root = privateStagingRoot.absolute;
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const SqliteStoreException(
        SqliteStoreIssue.invalidInput,
        'Invalid SQLite snapshot staging directory',
      );
    }
    if (!await _hasLiveDatabase()) return null;
    final staging = await root.createTemp('.sqlite-snapshot-');
    final snapshot = File.fromUri(staging.uri.resolve('snapshot.sqlite'));
    try {
      // 仅独占 Drift 连接，不开启事务；SQLite 生成含已提交 WAL 内容的整库快照。
      await _useDatabase(
        (database) => database.exclusively(
          () => database.customStatement('VACUUM INTO ?', [snapshot.path]),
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
  Future<void> closeWithTimeout(Duration timeout) => close().timeout(timeout);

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
    while (_activeOperations > 0) {
      final drained = _drained ??= Completer<void>();
      await drained.future;
    }
    var lease = _database;
    if (lease == null) {
      final opening = _opening;
      if (opening != null) {
        try {
          lease = await opening;
        } catch (_) {
          // 打开失败已在 _open 释放连接。
        } finally {
          if (identical(_opening, opening)) _opening = null;
        }
        if (lease != null) {
          _database = lease;
        }
      }
    }
    if (lease != null) {
      await lease.release();
      _database = null;
    }
    _opening = null;
  }
}

void _checkLiveFileName(String fileName) {
  if (fileName.isEmpty ||
      fileName == '.' ||
      fileName == '..' ||
      fileName.contains('/') ||
      fileName.contains('\\') ||
      fileName.contains(':')) {
    throw const SqliteStoreException(
      SqliteStoreIssue.invalidInput,
      'Invalid SQLite database file name',
    );
  }
}

// 外部格式继续使用手写 codec；此处只承载已有 v1 表，不生成格式 DTO。
base class _DocumentDatabase extends GeneratedDatabase {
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
    onUpgrade: (_, from, to) async {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Unsupported SQLite schema version',
      );
    },
  );
}

// 快照使用独立类型与只读连接，不与可写主库共用 Drift 的实例登记。
final class _SnapshotDocumentDatabase extends _DocumentDatabase {
  _SnapshotDocumentDatabase(super.executor);
}

Future<String?> _readRestoreTransactionId(
  _DocumentDatabase database,
  String namespace,
) async {
  final rows = await database
      .customSelect(
        'SELECT transaction_id FROM nyx_restore_namespaces WHERE namespace = ?',
        variables: [Variable.withString(namespace)],
      )
      .get();
  if (rows.isEmpty) return null;
  final transactionId = rows.single.data['transaction_id'];
  if (transactionId is! String || transactionId.isEmpty) {
    throw const SqliteStoreException(
      SqliteStoreIssue.unavailable,
      'Invalid SQLite restore transaction metadata',
    );
  }
  return transactionId;
}

final class _DriftDocumentTransaction
    implements SqliteRestoreDocumentTransaction {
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
    final deleted = await database.customUpdate(
      'DELETE FROM nyx_restore_namespaces '
      'WHERE namespace = ? AND transaction_id = ?',
      variables: [
        Variable.withString(namespace),
        Variable.withString(transactionId),
      ],
    );
    if (deleted != 1) {
      throw const SqliteStoreException(
        SqliteStoreIssue.conflict,
        'SQLite namespace belongs to another restore transaction',
      );
    }
  }

  @override
  Future<int?> readRevision(String namespace, String key) async {
    final rows = await database
        .customSelect(
          'SELECT revision FROM nyx_documents WHERE namespace = ? AND key = ? LIMIT 1',
          variables: [Variable.withString(namespace), Variable.withString(key)],
        )
        .get();
    if (rows.isEmpty) return null;
    final revision = rows.single.data['revision'];
    if (revision is! int) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Invalid SQLite document revision',
      );
    }
    return revision;
  }

  @override
  Future<bool> matchesRevision(
    String namespace,
    String key,
    int revision,
  ) async {
    final rows = await database
        .customSelect(
          'SELECT revision FROM nyx_documents WHERE namespace = ? AND key = ? LIMIT 1',
          variables: [Variable.withString(namespace), Variable.withString(key)],
        )
        .get();
    return rows.isNotEmpty && rows.single.data['revision'] == revision;
  }

  @override
  Future<void> writeDocument(
    SqliteDocumentRow row, {
    required bool insert,
  }) async {
    if (insert) {
      await database.customInsert(
        'INSERT INTO nyx_documents '
        '(namespace, key, revision, document, updated_at) VALUES (?, ?, ?, ?, ?)',
        variables: _variables(row),
      );
      return;
    }
    final updated = await database.customUpdate(
      'UPDATE nyx_documents SET revision = ?, document = ?, updated_at = ? '
      'WHERE namespace = ? AND key = ? AND revision = ?',
      variables: [
        Variable.withInt(row.revision),
        Variable.withString(row.document),
        Variable.withInt(row.updatedAt),
        Variable.withString(row.namespace),
        Variable.withString(row.key),
        Variable.withInt(row.revision - 1),
      ],
    );
    if (updated != 1) {
      throw const SqliteStoreException(
        SqliteStoreIssue.conflict,
        'SQLite document revision changed',
      );
    }
  }

  @override
  Future<void> deleteDocument(String namespace, String key) async {
    final deleted = await database.customUpdate(
      'DELETE FROM nyx_documents WHERE namespace = ? AND key = ?',
      variables: [Variable.withString(namespace), Variable.withString(key)],
    );
    if (deleted != 1) {
      throw const SqliteStoreException(
        SqliteStoreIssue.conflict,
        'SQLite document revision changed',
      );
    }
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
    if (rows.isEmpty) return;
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
  final rows = await database
      .customSelect(
        'SELECT namespace, key, revision, document, updated_at '
        'FROM nyx_documents WHERE namespace = ? ORDER BY key ASC LIMIT ?',
        variables: [
          Variable.withString(namespace),
          Variable.withInt(sqliteNamespaceSnapshotLimit + 1),
        ],
      )
      .get();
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
