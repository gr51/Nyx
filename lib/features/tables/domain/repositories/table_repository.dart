// 声明会话表格的读写、批量事务、冲突与变更订阅边界。
import '../models/table_approval.dart';
import '../models/table_batch.dart';
import '../models/table_query.dart';
import '../models/table_row.dart';
import '../models/table_schema.dart';

enum TableRepositoryIssue { conflict, notFound, unavailable, approvalStale }

final class TableRepositoryException implements Exception {
  const TableRepositoryException(this.issue, this.message);

  final TableRepositoryIssue issue;
  final String message;

  @override
  String toString() => message;
}

abstract interface class TableRepository {
  Future<List<TableDocument>> listTables(String sessionId);

  Future<TableDocument?> getTable(String sessionId, String tableId);

  Future<TableDocument> createTable(String sessionId, TableSchema schema);

  Future<TableDocument> insertRow(
    String sessionId,
    String tableId,
    Map<String, Object?> cells, {
    required int expectedRevision,
    String? rowId,
    String? sourceMessageId,
    int? sourceSwipeIndex,
  });

  Future<TableDocument> updateCell(
    String sessionId,
    String tableId,
    String rowId,
    String columnId,
    Object? value, {
    required int expectedRevision,
  });

  Future<TableDocument> updateRow(
    String sessionId,
    String tableId,
    String rowId,
    Map<String, Object?> cells, {
    required int expectedRevision,
  });

  Future<TableDocument> deleteRow(
    String sessionId,
    String tableId,
    String rowId, {
    required int expectedRevision,
  });

  Future<List<TableRowRecord>> queryRows(
    String sessionId,
    String tableId,
    TableQuery query,
  );

  Future<TableDocument> applyBatch(
    String sessionId,
    String tableId,
    Iterable<TableBatchOp> operations, {
    required int expectedRevision,
  });

  /// 仅发送此仓库实例成功提交的事件；不重放既有数据。
  Stream<TableChangeEvent> watchChanges(String sessionId, {String? tableId});

  Future<List<TableDocument>> exportAllForSession(String sessionId);

  /// 原子导入一组新表；任何表 ID 冲突都拒绝整组，不覆盖既有表。
  Future<List<TableDocument>> importAllForSession(
    String sessionId,
    Iterable<TableDocument> tables,
  );
}

abstract interface class TableGuardedWriteRepository implements TableRepository {
  @override
  Future<TableDocument> createTable(
    String sessionId,
    TableSchema schema, {
    bool Function()? canPublish,
  });

  @override
  Future<TableDocument> applyBatch(
    String sessionId,
    String tableId,
    Iterable<TableBatchOp> operations, {
    required int expectedRevision,
    bool Function()? canPublish,
  });
}

/// 草稿审批必须由仓库把来源、会话修订与租约带到最终 CAS 事务。
abstract interface class TableApprovalRepository {
  Future<TableDocument> approveDraft(
    TableExtractionDraft draft, {
    required TableApprovalGuard guard,
  });
}

/// 可选能力：仅在目标修订仍匹配时撤销最近一次提交。
abstract interface class TableUndoRepository {
  bool canUndoCommit(String sessionId, String tableId, int revision);

  Future<TableDocument> undoLastCommit(
    String sessionId,
    String tableId, {
    required int expectedRevision,
  });
}
