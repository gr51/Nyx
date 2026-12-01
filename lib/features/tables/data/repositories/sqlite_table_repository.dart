// 用单会话 SQLite 文档原子提交表格事务，并在提交成功后广播变更。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/core/storage/repository_operation_gate.dart';
import 'package:nyx/core/storage/sqlite_document_batch.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/table_approval.dart';
import '../../domain/models/table_batch.dart';
import '../../domain/models/table_query.dart';
import '../../domain/models/table_row.dart';
import '../../domain/models/table_schema.dart';
import '../../domain/repositories/table_repository.dart';
import '../../domain/services/table_exchange_codec.dart';

typedef _SessionTables = ({int? revision, List<TableDocument> tables});
typedef _UndoReceipt = ({
  TableDocument before,
  int afterRevision,
  String? afterDigest,
});

final class SqliteTableRepository
    implements
        TableRepository,
        TableApprovalRepository,
        TableUndoRepository,
        BackupWriterLifecycleOwner {
  SqliteTableRepository({
    required this._store,
    DateTime Function()? now,
    String Function()? newRowId,
  }) : _now = now ?? DateTime.now,
       _newRowId = newRowId ?? newOpaqueId;

  static const namespace = 'tables_v1';
  static const _undoNamespace = 'tables_undo_v1';
  static const _codec = TableExchangeCodec();
  final SqliteDocumentStore _store;
  final DateTime Function() _now;
  final String Function() _newRowId;
  final _events = StreamController<TableChangeEvent>.broadcast();
  final _undo = <(String, String), _UndoReceipt>{};
  final _operations = RepositoryOperationGate();
  final _sessionOperations = <String, Future<void>>{};
  Future<void>? _disposing;

  Future<T> _run<T>(
    String sessionId,
    FutureOr<T> Function() action, {
    bool writes = true,
  }) => _operations.run(() {
    final previous = _sessionOperations[sessionId] ?? Future<void>.value();
    final operation = previous
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .then((_) => action());
    final tail = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _sessionOperations[sessionId] = tail;
    unawaited(tail.then((_) {
      if (identical(_sessionOperations[sessionId], tail)) {
        _sessionOperations.remove(sessionId);
      }
    }));
    return operation;
  }, writes: writes);

  String _key(String sessionId) {
    validateTableId(sessionId, '会话 ID');
    return 'session:${sha256.convert(utf8.encode(sessionId))}';
  }

  String _tableDigest(TableDocument table) => sha256
      .convert(utf8.encode(jsonEncode(_codec.encodeDocument(table.sessionId, [table]))))
      .toString();

  String _undoKey(String sessionId, String tableId) {
    validateTableId(tableId, '表 ID');
    return '${_key(sessionId)}:${sha256.convert(utf8.encode(tableId))}';
  }

  _UndoReceipt _decodeUndo(SqliteRecord record, String sessionId) {
    final document = record.document;
    final before = _codec.decodeDocument(
      document['before'],
      expectedSessionId: sessionId,
    );
    final format = document['format'];
    final digest = document['afterDigest'];
    final validFormat =
        (format == 'tables-undo@1' && document.length == 3 && digest == null) ||
        (format == 'tables-undo@2' &&
            document.length == 4 &&
            digest is String &&
            RegExp(r'^[a-f0-9]{64}$').stringMatch(digest) == digest);
    if (record.revision < 1 ||
        !validFormat ||
        before.length != 1 ||
        document['afterRevision'] is! int ||
        document['afterRevision'] != before.single.revision + 1 ||
        record.key != _undoKey(sessionId, before.single.tableId)) {
      throw const FormatException('表格撤销回执无效');
    }
    return (
      before: before.single,
      afterRevision: before.single.revision + 1,
      afterDigest: digest as String?,
    );
  }

  Future<SqliteRecord?> _readUndo(String sessionId, String tableId) async {
    try {
      return await _store.read(_undoNamespace, _undoKey(sessionId, tableId));
    } on SqliteStoreException {
      throw const TableRepositoryException(
        TableRepositoryIssue.unavailable,
        '无法读取表格撤销回执',
      );
    }
  }

  // 分区存储用完整 CAS 快照更新辅助回执，普通文档存储仍支持逐键 CAS。
  Future<SqliteRecord?> _replaceUndo(
    String key,
    SqliteRecord? previous,
    Map<String, Object?>? document,
  ) async {
    try {
      final store = _store;
      if (store is SqliteNamespaceStore) {
        final records = await store.readNamespace(_undoNamespace);
        final matching = records.where((record) => record.key == key);
        final current = matching.isEmpty ? null : matching.single;
        if (current?.revision != previous?.revision ||
            jsonEncode(current?.document) != jsonEncode(previous?.document)) {
          throw const SqliteStoreException(
            SqliteStoreIssue.conflict,
            '撤销回执已变更',
          );
        }
        final next = document == null
            ? null
            : SqliteRecord(
                namespace: _undoNamespace,
                key: key,
                document: document,
                revision: (previous?.revision ?? 0) + 1,
                updatedAt: _now().toUtc(),
              );
        await store.replaceNamespace(
          _undoNamespace,
          [
            for (final record in records)
              if (record.key != key) record,
            ?next,
          ],
          expectedRecords: records,
        );
        return next;
      }
      if (document == null) {
        if (previous != null) {
          await store.delete(
            namespace: _undoNamespace,
            key: key,
            expectedRevision: previous.revision,
          );
        }
        return null;
      }
      final revision = await store.write(
        namespace: _undoNamespace,
        key: key,
        document: document,
        expectedRevision: previous?.revision,
      );
      return SqliteRecord(
        namespace: _undoNamespace,
        key: key,
        document: document,
        revision: revision,
        updatedAt: _now().toUtc(),
      );
    } on SqliteStoreException catch (error) {
      throw TableRepositoryException(
        error.issue == SqliteStoreIssue.conflict
            ? TableRepositoryIssue.conflict
            : TableRepositoryIssue.unavailable,
        '无法更新表格撤销回执',
      );
    }
  }

  Future<_SessionTables> _read(String sessionId) async {
    final key = _key(sessionId);
    try {
      final record = await _store.read(namespace, key);
      if (record == null) {
        return (revision: null, tables: const <TableDocument>[]);
      }
      if (record.revision < 1) throw const FormatException('修订号无效');
      return (
        revision: record.revision,
        tables: _codec.decodeDocument(
          record.document,
          expectedSessionId: sessionId,
        ),
      );
    } on FormatException {
      throw const TableRepositoryException(
        TableRepositoryIssue.unavailable,
        '会话表格数据损坏',
      );
    } on SqliteStoreException {
      throw const TableRepositoryException(
        TableRepositoryIssue.unavailable,
        '无法读取会话表格',
      );
    }
  }

  Future<void> _commit(
    String sessionId,
    _SessionTables previous,
    List<TableDocument> tables,
    Iterable<TableChangeEvent> events, {
    bool Function()? canPublish,
  }) async {
    final document = _codec.encodeDocument(sessionId, tables);
    try {
      // 审批条件在存储事务内与会话表格文档的 CAS 一同核对。
      final store = _store;
      if (canPublish != null) {
        if (store is! SqliteGuardedDocumentStore) {
          throw const TableRepositoryException(
            TableRepositoryIssue.unavailable,
            '当前存储不支持安全审批',
          );
        }
        await store.writeGuarded(
          namespace: namespace,
          key: _key(sessionId),
          document: document,
          expectedRevision: previous.revision,
          canPublish: canPublish,
        );
      } else {
        await store.write(
          namespace: namespace,
          key: _key(sessionId),
          document: document,
          expectedRevision: previous.revision,
        );
      }
    } on SqliteDocumentWriteRejected {
      throw _staleApproval;
    } on SqliteStoreException catch (error) {
      _throwCommitError(error);
    }
    _publish(events);
  }

  Future<void> _commitTableAndUndo(
    String sessionId,
    _SessionTables previous,
    List<TableDocument> tables,
    TableDocument before,
    TableDocument after,
    SqliteRecord? oldReceipt, {
    bool Function()? canPublish,
  }) async {
    final store = _store;
    final tableKey = _key(sessionId);
    final batch = switch (store) {
      final SqliteAtomicBatchStore batch => batch,
      _ => null,
    };
    if (batch == null) {
      // 旧文档存储继续可用，但显式保留其非原子兼容语义。
      await _commit(sessionId, previous, tables, const [], canPublish: canPublish);
      final undoKey = _undoKey(sessionId, after.tableId);
      try {
        await _replaceUndo(undoKey, oldReceipt, {
          'format': 'tables-undo@2',
          'before': _codec.encodeDocument(sessionId, [before]),
          'afterRevision': after.revision,
          'afterDigest': _tableDigest(after),
        });
      } on TableRepositoryException {
        // 旧存储无法把回执和表格放进同一事务，不能回滚已提交的表格。
        _undo.remove((sessionId, after.tableId));
      }
      return;
    }
    final undoKey = _undoKey(sessionId, after.tableId);
    final tableRecord = SqliteRecord(
      namespace: namespace,
      key: tableKey,
      document: _codec.encodeDocument(sessionId, tables),
      revision: (previous.revision ?? 0) + 1,
      updatedAt: _now().toUtc(),
    );
    final receiptRecord = SqliteRecord(
      namespace: _undoNamespace,
      key: undoKey,
      document: {
        'format': 'tables-undo@2',
        'before': _codec.encodeDocument(sessionId, [before]),
        'afterRevision': after.revision,
        'afterDigest': _tableDigest(after),
      },
      revision: (oldReceipt?.revision ?? 0) + 1,
      updatedAt: _now().toUtc(),
    );
    try {
      await batch.applyDocumentBatch(
        expected: [
          SqliteDocumentExpectation(
            namespace: namespace,
            key: tableKey,
            revision: previous.revision,
          ),
          SqliteDocumentExpectation(
            namespace: _undoNamespace,
            key: undoKey,
            revision: oldReceipt?.revision,
          ),
        ],
        upserts: [tableRecord, receiptRecord],
        deletes: const [],
        canPublish: canPublish,
      );
    } on SqliteDocumentWriteRejected {
      throw _staleApproval;
    } on SqliteStoreException catch (error) {
      _throwCommitError(error);
    }
  }

  Never _throwCommitError(SqliteStoreException error) {
    switch (error.issue) {
      case SqliteStoreIssue.conflict:
        throw const TableRepositoryException(
          TableRepositoryIssue.conflict,
          '会话表格已变更，请刷新后重试',
        );
      case SqliteStoreIssue.invalidInput:
        throw const FormatException('会话表格总大小不能超过 1 MiB');
      case SqliteStoreIssue.unavailable:
        throw const TableRepositoryException(
          TableRepositoryIssue.unavailable,
          '无法保存会话表格',
        );
    }
  }

  void _publish(Iterable<TableChangeEvent> events) {
    if (_events.isClosed) return;
    for (final event in events) {
      _events.add(event);
    }
  }

  @override
  Future<List<TableDocument>> listTables(String sessionId) => _run(
    sessionId,
    () => _listTables(sessionId, cleanOrphans: !_operations.paused),
    writes: false,
  );

  Future<List<TableDocument>> _listTables(
    String sessionId, {
    required bool cleanOrphans,
  }) async {
    final tables = (await _read(sessionId)).tables;
    _undo.removeWhere((key, _) => key.$1 == sessionId);
    try {
      for (final table in tables) {
        final key = (sessionId, table.tableId);
        final cached = _undo[key];
        if (cached?.afterRevision == table.revision) continue;
        final record = await _readUndo(sessionId, table.tableId);
        if (record == null) continue;
        final receipt = _decodeUndo(record, sessionId);
        final digest = _tableDigest(table);
        if (receipt.afterRevision == table.revision &&
            (receipt.afterDigest == null || receipt.afterDigest == digest)) {
          _undo[key] = receipt;
        }
      }
      // 当前接口没有整表删除；备份恢复等外部删除后清理遗留回执。
      final store = _store;
      if (cleanOrphans && store is SqliteNamespaceStore) {
        final prefix = '${_key(sessionId)}:';
        final keys = {
          for (final table in tables) _undoKey(sessionId, table.tableId),
        };
        for (final record in await store.readNamespace(_undoNamespace)) {
          if (record.key.startsWith(prefix) && !keys.contains(record.key)) {
            await _replaceUndo(record.key, record, null);
          }
        }
      }
    } on FormatException {
      throw const TableRepositoryException(
        TableRepositoryIssue.unavailable,
        '表格撤销回执损坏',
      );
    } on SqliteStoreException {
      throw const TableRepositoryException(
        TableRepositoryIssue.unavailable,
        '无法读取表格撤销回执',
      );
    }
    return tables;
  }

  @override
  Future<TableDocument?> getTable(String sessionId, String tableId) =>
      _run(
        sessionId,
        () => _getTable(sessionId, tableId, cleanOrphans: !_operations.paused),
        writes: false,
      );

  Future<TableDocument?> _getTable(
    String sessionId,
    String tableId, {
    required bool cleanOrphans,
  }) async {
    validateTableId(tableId, '表 ID');
    for (final table in await _listTables(sessionId, cleanOrphans: cleanOrphans)) {
      if (table.tableId == tableId) return table;
    }
    return null;
  }

  @override
  Future<TableDocument> createTable(
    String sessionId,
    TableSchema schema,
  ) => _run(sessionId, () => _createTable(sessionId, schema));

  Future<TableDocument> _createTable(
    String sessionId,
    TableSchema schema,
  ) async {
    schema.validate();
    final previous = await _read(sessionId);
    if (previous.tables.any((table) => table.tableId == schema.id)) {
      throw const TableRepositoryException(
        TableRepositoryIssue.conflict,
        '表 ID 已存在',
      );
    }
    final table = TableDocument(
      sessionId: sessionId,
      tableId: schema.id,
      schema: schema,
      rows: const [],
      revision: 1,
    );
    await _commit(
      sessionId,
      previous,
      [...previous.tables, table],
      [_event(table, TableChangeKind.created)],
    );
    return table;
  }

  @override
  Future<TableDocument> insertRow(
    String sessionId,
    String tableId,
    Map<String, Object?> cells, {
    required int expectedRevision,
    String? rowId,
    String? sourceMessageId,
    int? sourceSwipeIndex,
  }) => _apply(
    sessionId,
    tableId,
    [
      TableBatchOp.insertRow(
        rowId: rowId,
        cells: cells,
        sourceMessageId: sourceMessageId,
        sourceSwipeIndex: sourceSwipeIndex,
      ),
    ],
    expectedRevision,
    TableChangeKind.rowInserted,
  );

  @override
  Future<TableDocument> updateCell(
    String sessionId,
    String tableId,
    String rowId,
    String columnId,
    Object? value, {
    required int expectedRevision,
  }) => _apply(
    sessionId,
    tableId,
    [TableBatchOp.updateCell(rowId: rowId, columnId: columnId, value: value)],
    expectedRevision,
    TableChangeKind.rowUpdated,
  );

  @override
  Future<TableDocument> updateRow(
    String sessionId,
    String tableId,
    String rowId,
    Map<String, Object?> cells, {
    required int expectedRevision,
  }) => _apply(
    sessionId,
    tableId,
    [TableBatchOp.updateRow(rowId: rowId, cells: cells)],
    expectedRevision,
    TableChangeKind.rowUpdated,
  );

  @override
  Future<TableDocument> deleteRow(
    String sessionId,
    String tableId,
    String rowId, {
    required int expectedRevision,
  }) => _apply(
    sessionId,
    tableId,
    [TableBatchOp.deleteRow(rowId: rowId)],
    expectedRevision,
    TableChangeKind.rowDeleted,
  );

  @override
  Future<TableDocument> applyBatch(
    String sessionId,
    String tableId,
    Iterable<TableBatchOp> operations, {
    required int expectedRevision,
  }) => _apply(
    sessionId,
    tableId,
    operations,
    expectedRevision,
    TableChangeKind.batch,
  );

  @override
  Future<TableDocument> approveDraft(
    TableExtractionDraft draft, {
    required TableApprovalGuard guard,
  }) => _run(draft.sessionId, () {
    bool canPublish() =>
        !_operations.retired && guard.isCurrentFor(draft);
    if (!canPublish()) throw _staleApproval;
    if (_store is! SqliteGuardedDocumentStore) {
      throw const TableRepositoryException(
        TableRepositoryIssue.unavailable,
        '当前存储不支持安全审批',
      );
    }
    return _applyAccepted(
      draft.sessionId,
      draft.tableId,
      draft.operations,
      draft.expectedRevision,
      TableChangeKind.batch,
      canPublish: canPublish,
    );
  });

  static const _staleApproval = TableRepositoryException(
    TableRepositoryIssue.approvalStale,
    '来源、会话或授权已变更，请重新提取后审阅',
  );

  Future<TableDocument> _apply(
    String sessionId,
    String tableId,
    Iterable<TableBatchOp> operations,
    int expectedRevision,
    TableChangeKind kind,
  ) => _run(
    sessionId,
    () => _applyAccepted(sessionId, tableId, operations, expectedRevision, kind),
  );

  Future<TableDocument> _applyAccepted(
    String sessionId,
    String tableId,
    Iterable<TableBatchOp> operations,
    int expectedRevision,
    TableChangeKind kind, {
    bool Function()? canPublish,
  }) async {
    validateTableId(tableId, '表 ID');
    if (expectedRevision < 1) throw const FormatException('修订号无效');
    final batch = List<TableBatchOp>.of(operations);
    final previous = await _read(sessionId);
    final index = previous.tables.indexWhere(
      (table) => table.tableId == tableId,
    );
    if (index < 0 || previous.tables[index].revision != expectedRevision) {
      throw const TableRepositoryException(
        TableRepositoryIssue.conflict,
        '表格已变更，请重新打开后再编辑',
      );
    }
    final current = previous.tables[index];
    if (canPublish != null && !canPublish()) throw _staleApproval;
    if (batch.isEmpty) return current;
    final schema = current.schema;
    final rows = {for (final row in current.rows) row.rowId: row};
    final affected = <String>{};
    var changed = false;
    final now = _now().toUtc();
    for (final op in batch) {
      final rowId =
          op.rowId ??
          (op.kind == TableBatchOpKind.insertRow ? _newRowId() : '');
      validateTableId(rowId, '行 ID');
      final existing = rows[rowId];
      switch (op.kind) {
        case TableBatchOpKind.insertRow:
          final row = TableRowRecord(
            rowId: rowId,
            cells: schema.prepareCells(op.cells, useDefaults: true),
            sourceMessageId: op.sourceMessageId,
            sourceSwipeIndex: op.sourceSwipeIndex,
            updatedAt: now,
          );
          row.validate(schema);
          if (existing != null) {
            if (!affected.contains(rowId) && row.isSourceReplayOf(existing)) {
              continue;
            }
            throw const FormatException('行 ID 已存在或内容已修改');
          }
          rows[rowId] = row;
        case TableBatchOpKind.updateCell:
        case TableBatchOpKind.updateRow:
          if (existing == null) throw _missingRow;
          if (op.cells.isEmpty) throw const FormatException('没有要更新的列');
          final row = TableRowRecord(
            rowId: rowId,
            cells: {...existing.cells, ...op.cells},
            sourceMessageId: existing.sourceMessageId,
            sourceSwipeIndex: existing.sourceSwipeIndex,
            updatedAt: now,
          );
          row.validate(schema);
          rows[rowId] = row;
        case TableBatchOpKind.deleteRow:
          if (existing == null) throw _missingRow;
          rows.remove(rowId);
      }
      affected.add(rowId);
      changed = true;
    }
    if (canPublish != null && !canPublish()) throw _staleApproval;
    if (!changed) return current;
    final next = TableDocument(
      sessionId: sessionId,
      tableId: tableId,
      schema: schema,
      rows: rows.values,
      revision: current.revision + 1,
    );
    // 唯一性在最终快照检查，允许同一批里交换两行的唯一键。
    final tables = List<TableDocument>.of(previous.tables)..[index] = next;
    final document = _codec.encodeDocument(sessionId, tables);
    if (utf8.encode(jsonEncode(document)).length >
        SqliteDocumentStore.maxDocumentBytes) {
      throw const FormatException('会话表格总大小不能超过 1 MiB');
    }
    final oldReceipt = await _readUndo(sessionId, tableId);
    final receipt = (
      before: current,
      afterRevision: next.revision,
      afterDigest: _tableDigest(next),
    );
    await _commitTableAndUndo(
      sessionId,
      previous,
      tables,
      current,
      next,
      oldReceipt,
      canPublish: canPublish,
    );
    _undo[(sessionId, tableId)] = receipt;
    _publish([_event(next, kind, affected)]);
    return next;
  }

  @override
  bool canUndoCommit(String sessionId, String tableId, int revision) =>
      !_operations.retired &&
      _undo[(sessionId, tableId)]?.afterRevision == revision;

  @override
  Future<TableDocument> undoLastCommit(
    String sessionId,
    String tableId, {
    required int expectedRevision,
  }) => _run(
    sessionId,
    () => _undoLastCommit(sessionId, tableId, expectedRevision),
  );

  Future<TableDocument> _undoLastCommit(
    String sessionId,
    String tableId,
    int expectedRevision,
  ) async {
    final cached = _undo[(sessionId, tableId)];
    final record = await _readUndo(sessionId, tableId);
    if (record == null) {
      _undo.remove((sessionId, tableId));
      throw const TableRepositoryException(
        TableRepositoryIssue.notFound,
        '没有可撤销的表格提交',
      );
    }
    final _UndoReceipt receipt;
    try {
      receipt = _decodeUndo(record, sessionId);
    } on FormatException {
      throw const TableRepositoryException(
        TableRepositoryIssue.unavailable,
        '表格撤销回执损坏',
      );
    }
    final previous = await _read(sessionId);
    final index = previous.tables.indexWhere(
      (table) => table.tableId == tableId,
    );
    if (index < 0 ||
        (cached != null &&
            (cached.afterRevision != receipt.afterRevision ||
                cached.afterDigest != receipt.afterDigest)) ||
        previous.tables[index].revision != expectedRevision ||
        expectedRevision != receipt.afterRevision) {
      throw const TableRepositoryException(
        TableRepositoryIssue.conflict,
        '表格已在提交后变更，无法安全撤销',
      );
    }
    final current = previous.tables[index];
    if (receipt.afterDigest != null &&
        receipt.afterDigest != _tableDigest(current)) {
      throw const TableRepositoryException(
        TableRepositoryIssue.conflict,
        '表格提交内容已变更，无法安全撤销',
      );
    }
    final restored = TableDocument(
      sessionId: sessionId,
      tableId: tableId,
      schema: receipt.before.schema,
      rows: receipt.before.rows,
      revision: current.revision + 1,
    );
    final tables = List<TableDocument>.of(previous.tables)..[index] = restored;
    final store = _store;
    if (store case final SqliteAtomicBatchStore batch) {
      try {
        await batch.applyDocumentBatch(
          expected: [
            SqliteDocumentExpectation(
              namespace: namespace,
              key: _key(sessionId),
              revision: previous.revision,
            ),
            SqliteDocumentExpectation(
              namespace: _undoNamespace,
              key: record.key,
              revision: record.revision,
            ),
          ],
          upserts: [
            SqliteRecord(
              namespace: namespace,
              key: _key(sessionId),
              document: _codec.encodeDocument(sessionId, tables),
              revision: (previous.revision ?? 0) + 1,
              updatedAt: _now().toUtc(),
            ),
          ],
          deletes: [
            SqliteDocumentKey(namespace: _undoNamespace, key: record.key),
          ],
        );
      } on SqliteStoreException catch (error) {
        _throwCommitError(error);
      }
    } else {
      await _commit(sessionId, previous, tables, const []);
      await _replaceUndo(record.key, record, null);
    }
    _undo.remove((sessionId, tableId));
    _publish([
      _event(restored, TableChangeKind.undone, [
        ...current.rows.map((row) => row.rowId),
        ...restored.rows.map((row) => row.rowId),
      ]),
    ]);
    return restored;
  }

  static const _missingRow = TableRepositoryException(
    TableRepositoryIssue.notFound,
    '行不存在',
  );

  @override
  Future<List<TableRowRecord>> queryRows(
    String sessionId,
    String tableId,
    TableQuery query,
  ) => _run(sessionId, () async {
    final table = await _getTable(
      sessionId,
      tableId,
      cleanOrphans: !_operations.paused,
    );
    if (table == null) {
      throw const TableRepositoryException(
        TableRepositoryIssue.notFound,
        '表不存在',
      );
    }
    return query.apply(table);
  }, writes: false);

  @override
  Stream<TableChangeEvent> watchChanges(String sessionId, {String? tableId}) {
    if (_operations.retired) throw StateError('表格仓库已关闭');
    validateTableId(sessionId, '会话 ID');
    if (tableId != null) validateTableId(tableId, '表 ID');
    return _events.stream.where(
      (event) =>
          event.sessionId == sessionId &&
          (tableId == null || event.tableId == tableId),
    );
  }

  @override
  Future<List<TableDocument>> exportAllForSession(String sessionId) =>
      listTables(sessionId);

  @override
  Future<List<TableDocument>> importAllForSession(
    String sessionId,
    Iterable<TableDocument> tables,
  ) => _run(sessionId, () => _importAllForSession(sessionId, tables));

  Future<List<TableDocument>> _importAllForSession(
    String sessionId,
    Iterable<TableDocument> tables,
  ) async {
    final incoming = List<TableDocument>.of(tables);
    final previous = await _read(sessionId);
    if (incoming.isEmpty) return const [];
    final ids = {for (final table in previous.tables) table.tableId};
    final imported = <TableDocument>[];
    final sourceSessionId = incoming.first.sessionId;
    for (final table in incoming) {
      table.validate();
      if (table.sessionId != sourceSessionId) {
        throw const FormatException('导入的表格必须来自同一会话');
      }
      if (!ids.add(table.tableId)) {
        throw const TableRepositoryException(
          TableRepositoryIssue.conflict,
          '导入的表 ID 重复或已存在，未导入任何表格',
        );
      }
      imported.add(
        TableDocument(
          sessionId: sessionId,
          tableId: table.tableId,
          schema: table.schema,
          // 消息 ID 只在原会话内可用。
          rows: sessionId == sourceSessionId
              ? table.rows
              : table.rows.map(
                  (row) => TableRowRecord(
                    rowId: row.rowId,
                    cells: row.cells,
                    updatedAt: row.updatedAt,
                  ),
                ),
          revision: 1,
        ),
      );
    }
    await _commit(
      sessionId,
      previous,
      [...previous.tables, ...imported],
      [
        for (final table in imported)
          _event(
            table,
            TableChangeKind.imported,
            table.rows.map((row) => row.rowId),
          ),
      ],
    );
    return List.unmodifiable(imported);
  }

  static TableChangeEvent _event(
    TableDocument table,
    TableChangeKind kind, [
    Iterable<String> ids = const [],
  ]) => TableChangeEvent(
    sessionId: table.sessionId,
    tableId: table.tableId,
    revision: table.revision,
    kind: kind,
    affectedRowIds: ids,
  );

  @override
  void pauseForBackup() => _operations.pause();

  @override
  Future<void> drainForBackup() => _operations.drain();

  @override
  Future<void> resumeAfterBackup() async => _operations.resume();

  @override
  void retireAfterRestore() => _operations.retire();

  /// 等待已接受的事务和回执清理；底层存储由注入方管理。
  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    retireAfterRestore();
    try {
      await _operations.drain(reportFailures: false);
    } finally {
      _undo.clear();
      // 订阅暂停不能延迟底层连接的关闭。
      unawaited(_events.close());
    }
  }
}
