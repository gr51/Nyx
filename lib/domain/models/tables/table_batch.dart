// 描述可以在同一事务内按顺序执行的表格行操作。
enum TableBatchOpKind { insertRow, updateCell, updateRow, deleteRow }

final class TableBatchOp {
  TableBatchOp.insertRow({
    this.rowId,
    required Map<String, Object?> cells,
    this.sourceMessageId,
    this.sourceSwipeIndex,
  }) : kind = TableBatchOpKind.insertRow,
       cells = Map.unmodifiable(cells);

  TableBatchOp.updateCell({
    required String this.rowId,
    required String columnId,
    required Object? value,
  }) : kind = TableBatchOpKind.updateCell,
       cells = Map.unmodifiable({columnId: value}),
       sourceMessageId = null,
       sourceSwipeIndex = null;

  /// 更新提供的列；其余列和原来源保持不变。
  TableBatchOp.updateRow({
    required String this.rowId,
    required Map<String, Object?> cells,
  }) : kind = TableBatchOpKind.updateRow,
       cells = Map.unmodifiable(cells),
       sourceMessageId = null,
       sourceSwipeIndex = null;

  const TableBatchOp.deleteRow({required String this.rowId})
    : kind = TableBatchOpKind.deleteRow,
      cells = const {},
      sourceMessageId = null,
      sourceSwipeIndex = null;

  final TableBatchOpKind kind;
  final String? rowId;
  final Map<String, Object?> cells;
  final String? sourceMessageId;
  final int? sourceSwipeIndex;
}
