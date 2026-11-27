// 展示同一批表格行的窄屏卡片和宽屏滚动视图，并提供单元格与行操作。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/table_row.dart';
import '../../domain/models/table_schema.dart';

typedef TableCellPressed = void Function(
  TableRowRecord row,
  TableColumn column,
);

class TableRowCard extends StatelessWidget {
  const TableRowCard({
    super.key,
    required this.row,
    required this.columns,
    this.onCellPressed,
    this.onDelete,
    this.onJumpToMessageId,
  });

  final TableRowRecord row;
  final List<TableColumn> columns;
  final TableCellPressed? onCellPressed;
  final ValueChanged<TableRowRecord>? onDelete;
  final ValueChanged<String>? onJumpToMessageId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final column in columns)
            InkWell(
              onTap: onCellPressed == null
                  ? null
                  : () => onCellPressed!(row, column),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 2,
                      child: Text(
                        column.name,
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: Text(
                        tableCellLabel(row.cells[column.id]),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: row.cells[column.id] == null
                            ? TextStyle(
                                color: theme.colorScheme.onSurfaceVariant,
                              )
                            : null,
                      ),
                    ),
                    if (onCellPressed != null) ...[
                      const SizedBox(width: 8),
                      Icon(
                        Icons.edit_outlined,
                        size: 16,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _SourceButton(row: row, onJump: onJumpToMessageId),
                  ),
                ),
                _DeleteButton(row: row, onDelete: onDelete),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class TableRowsGrid extends StatelessWidget {
  const TableRowsGrid({
    super.key,
    required this.rows,
    required this.columns,
    this.onCellPressed,
    this.onDelete,
    this.onJumpToMessageId,
  });

  final List<TableRowRecord> rows;
  final List<TableColumn> columns;
  final TableCellPressed? onCellPressed;
  final ValueChanged<TableRowRecord>? onDelete;
  final ValueChanged<String>? onJumpToMessageId;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: DataTable(
      columnSpacing: 20,
      dataRowMinHeight: 48,
      dataRowMaxHeight: 64,
      columns: [
        for (final column in columns)
          DataColumn(
            numeric: column.type == TableColumnType.number,
            label: SizedBox(
              width: 148,
              child: Text(column.name, overflow: TextOverflow.ellipsis),
            ),
          ),
        const DataColumn(label: Text('操作')),
      ],
      rows: [
        for (final row in rows)
          DataRow(
            key: ValueKey(row.rowId),
            cells: [
              for (final column in columns)
                DataCell(
                  SizedBox(
                    width: 148,
                    child: Text(
                      tableCellLabel(row.cells[column.id]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  onTap: onCellPressed == null
                      ? null
                      : () => onCellPressed!(row, column),
                ),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SourceButton(row: row, onJump: onJumpToMessageId),
                    _DeleteButton(row: row, onDelete: onDelete),
                  ],
                ),
              ),
            ],
          ),
      ],
    ),
  );
}

String tableCellLabel(Object? value) => switch (value) {
  null => '未设置',
  '' => '空文本',
  true => '是',
  false => '否',
  _ => value.toString(),
};

class _SourceButton extends StatelessWidget {
  const _SourceButton({required this.row, required this.onJump});

  final TableRowRecord row;
  final ValueChanged<String>? onJump;

  @override
  Widget build(BuildContext context) {
    final messageId = row.sourceMessageId;
    if (messageId == null || onJump == null) return const SizedBox.shrink();
    return TextButton.icon(
      onPressed: () => onJump!(messageId),
      icon: const Icon(Icons.link),
      label: const Text('来源消息'),
    );
  }
}

class _DeleteButton extends StatelessWidget {
  const _DeleteButton({required this.row, required this.onDelete});

  final TableRowRecord row;
  final ValueChanged<TableRowRecord>? onDelete;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '删除行',
    onPressed: onDelete == null ? null : () => onDelete!(row),
    icon: const Icon(Icons.delete_outline),
  );
}
