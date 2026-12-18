// 定义行记录、已提交表格快照以及绑定候选版本的提取草稿。
import 'table_approval.dart';
import 'table_batch.dart';
import 'table_schema.dart';

final class TableRowRecord {
  TableRowRecord({
    required this.rowId,
    required Map<String, Object?> cells,
    this.sourceMessageId,
    this.sourceSwipeIndex,
    required this.updatedAt,
  }) : cells = Map.unmodifiable(cells);

  final String rowId;
  final Map<String, Object?> cells;
  final String? sourceMessageId;
  final int? sourceSwipeIndex;
  final DateTime updatedAt;

  /// 只对有来源的新增行认定重放，普通手工行的重复 ID 仍是冲突。
  bool isSourceReplayOf(TableRowRecord previous) =>
      rowId == previous.rowId &&
      sourceMessageId != null &&
      sourceMessageId == previous.sourceMessageId &&
      sourceSwipeIndex == previous.sourceSwipeIndex &&
      cells.length == previous.cells.length &&
      cells.entries.every(
        (cell) =>
            previous.cells.containsKey(cell.key) &&
            previous.cells[cell.key] == cell.value,
      );

  void validate(TableSchema schema) {
    validateTableId(rowId, '行 ID');
    validateTableSource(sourceMessageId, sourceSwipeIndex);
    schema.validateCells(cells);
  }
}

final class TableDocument {
  TableDocument({
    required this.sessionId,
    required this.tableId,
    required this.schema,
    required Iterable<TableRowRecord> rows,
    required this.revision,
  }) : rows = List.unmodifiable(rows);

  final String sessionId;
  final String tableId;
  final TableSchema schema;
  final List<TableRowRecord> rows;
  final int revision;

  void validate() {
    validateTableId(sessionId, '会话 ID');
    schema.validate();
    if (tableId != schema.id || revision < 1) {
      throw const FormatException('表 ID 或修订号无效');
    }
    final ids = <String>{};
    for (final row in rows) {
      row.validate(schema);
      if (!ids.add(row.rowId)) throw const FormatException('行 ID 重复');
    }
    schema.validateUniqueCells(rows.map((row) => row.cells));
  }
}

/// 审批要使用提取时的修订号；右滑换稿不改变该草稿记录的来源。
final class TableExtractionDraft {
  TableExtractionDraft({
    required this.id,
    required this.sessionId,
    required this.tableId,
    required this.expectedRevision,
    required Iterable<TableBatchOp> operations,
    this.sourceMessageId,
    this.sourceSwipeIndex,
    this.sourceCandidateValue,
    this.sourceCandidateId,
    this.sourceSessionRevision,
    this.approvalGuard,
  }) : operations = List.unmodifiable(
         operations.map(
           (op) =>
               op.kind == TableBatchOpKind.insertRow && sourceMessageId != null
               ? TableBatchOp.insertRow(
                   rowId: op.rowId,
                   cells: op.cells,
                   sourceMessageId: sourceMessageId,
                   sourceSwipeIndex: sourceSwipeIndex,
                 )
               : op,
         ),
       ) {
    validateTableId(id, '草稿 ID');
    validateTableId(sessionId, '会话 ID');
    validateTableId(tableId, '表 ID');
    validateTableSource(sourceMessageId, sourceSwipeIndex);
    if ((sourceCandidateValue != null ||
            sourceCandidateId != null ||
            sourceSessionRevision != null) &&
        (sourceMessageId == null || sourceSwipeIndex == null)) {
      throw const FormatException('候选信息缺少来源坐标');
    }
    if (sourceCandidateId case final id?) {
      if (id.trim().isEmpty || id.length > 224) {
        throw const FormatException('来源候选 ID 无效');
      }
    }
    if (sourceSessionRevision case final revision? when revision < 0) {
      throw const FormatException('来源会话修订号无效');
    }
    if (expectedRevision < 1 || this.operations.isEmpty) {
      throw const FormatException('草稿缺少操作或有效修订号');
    }
  }

  final String id;
  final String sessionId;
  final String tableId;
  final int expectedRevision;
  final List<TableBatchOp> operations;
  final String? sourceMessageId;
  final int? sourceSwipeIndex;

  /// 提取依据的原始候选正文。
  final String? sourceCandidateValue;

  /// 同一候选移动后仍使用此身份；旧草稿使用原下标。
  final String? sourceCandidateId;

  /// 读取来源时的聊天会话修订，与 [expectedRevision] 的表格修订独立。
  final int? sourceSessionRevision;

  /// 由读取来源的宿主捕获，不参与导入导出或持久化。
  final TableApprovalGuard? approvalGuard;
}

void validateTableSource(String? messageId, int? swipeIndex) {
  if (messageId != null) validateTableId(messageId, '来源消息 ID');
  if (swipeIndex != null && (messageId == null || swipeIndex < 0)) {
    throw const FormatException('来源消息的候选索引无效');
  }
}
