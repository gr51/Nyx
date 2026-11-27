// 用单会话 SQLite 文档原子提交表格事务，并在提交成功后广播变更。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/table_batch.dart';
import '../../domain/models/table_query.dart';
import '../../domain/models/table_row.dart';
import '../../domain/models/table_schema.dart';
import '../../domain/repositories/table_repository.dart';
import '../../domain/services/table_exchange_codec.dart';

typedef _SessionTables = ({int? revision, List<TableDocument> tables});

final class SqliteTableRepository implements TableRepository {
  SqliteTableRepository({
    required SqliteDocumentStore store,
    DateTime Function()? now,
    String Function()? newRowId,
  }) : _store = store,
       _now = now ?? DateTime.now,
       _newRowId = newRowId ?? newOpaqueId;

  static const namespace = 'tables_v1';
  static const _codec = TableExchangeCodec();
  final SqliteDocumentStore _store;
  final DateTime Function() _now;
  final String Function() _newRowId;
  final _events = StreamController<TableChangeEvent>.broadcast();

  String _key(String sessionId) {
    validateTableId(sessionId, '会话 ID');
    return 'session:${sha256.convert(utf8.encode(sessionId))}';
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
    Iterable<TableChangeEvent> events,
  ) async {
    final document = _codec.encodeDocument(sessionId, tables);
    try {
      // 这里的 CAS 使用会话文档修订号，能发现读取快照之后发生的任何写入。
      await _store.write(
        namespace: namespace,
        key: _key(sessionId),
        document: document,
        expectedRevision: previous.revision,
      );
    } on SqliteStoreException catch (error) {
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
    if (!_events.isClosed) {
      for (final event in events) {
        _events.add(event);
      }
    }
  }

  @override
  Future<List<TableDocument>> listTables(String sessionId) async =>
      (await _read(sessionId)).tables;

  @override
  Future<TableDocument?> getTable(String sessionId, String tableId) async {
    validateTableId(tableId, '表 ID');
    for (final table in await listTables(sessionId)) {
      if (table.tableId == tableId) return table;
    }
    return null;
  }

  @override
  Future<TableDocument> createTable(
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

  Future<TableDocument> _apply(
    String sessionId,
    String tableId,
    Iterable<TableBatchOp> operations,
    int expectedRevision,
    TableChangeKind kind,
  ) async {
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
    if (batch.isEmpty) return current;
    final schema = current.schema;
    final rows = {for (final row in current.rows) row.rowId: row};
    final affected = <String>{};
    final now = _now().toUtc();
    for (final op in batch) {
      final rowId =
          op.rowId ??
          (op.kind == TableBatchOpKind.insertRow ? _newRowId() : '');
      validateTableId(rowId, '行 ID');
      final existing = rows[rowId];
      switch (op.kind) {
        case TableBatchOpKind.insertRow:
          if (existing != null) throw const FormatException('行 ID 已存在');
          final row = TableRowRecord(
            rowId: rowId,
            cells: schema.prepareCells(op.cells, useDefaults: true),
            sourceMessageId: op.sourceMessageId,
            sourceSwipeIndex: op.sourceSwipeIndex,
            updatedAt: now,
          );
          row.validate(schema);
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
    }
    final next = TableDocument(
      sessionId: sessionId,
      tableId: tableId,
      schema: schema,
      rows: rows.values,
      revision: current.revision + 1,
    );
    // 唯一性在最终快照检查，允许同一批里交换两行的唯一键。
    final tables = List<TableDocument>.of(previous.tables)..[index] = next;
    await _commit(sessionId, previous, tables, [_event(next, kind, affected)]);
    return next;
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
  ) async {
    final table = await getTable(sessionId, tableId);
    if (table == null) {
      throw const TableRepositoryException(
        TableRepositoryIssue.notFound,
        '表不存在',
      );
    }
    return query.apply(table);
  }

  @override
  Stream<TableChangeEvent> watchChanges(String sessionId, {String? tableId}) {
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

  /// 释放订阅；底层存储由注入方管理。
  Future<void> dispose() => _events.close();
}
