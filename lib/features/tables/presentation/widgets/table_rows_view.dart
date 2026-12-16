// 展示同一批表格行的窄屏卡片和宽屏滚动视图，并提供单元格与行操作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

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
    final s = NyxStrings.of(context);
    final hasActions =
        (row.sourceMessageId != null && onJumpToMessageId != null) ||
        onDelete != null;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (index, column) in columns.indexed) ...[
            if (index > 0) const Divider(height: 1),
            InkWell(
              onTap: onCellPressed == null
                  ? null
                  : () => onCellPressed!(row, column),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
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
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 3,
                        child: Text(
                          tableCellLabel(row.cells[column.id], s),
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: _isEmptyCell(row.cells[column.id])
                              ? theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                )
                              : theme.textTheme.bodyMedium,
                        ),
                      ),
                      if (onCellPressed != null) ...[
                        const SizedBox(width: 8),
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.edit_outlined,
                            size: 16,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (hasActions) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    final rowMaxHeight = MediaQuery.textScalerOf(context).scale(68).clamp(64.0, 148.0);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) => Scrollbar(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: DataTable(
                horizontalMargin: 16,
                columnSpacing: 20,
                dataRowMinHeight: 48,
                dataRowMaxHeight: rowMaxHeight,
                headingRowColor: WidgetStatePropertyAll(
                  theme.colorScheme.surfaceContainerLow,
                ),
                dividerThickness: 1,
                columns: [
                  for (final column in columns)
                    DataColumn(
                      numeric: column.type == TableColumnType.number,
                      label: SizedBox(
                        width: 148,
                        child: Text(
                          column.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: column.type == TableColumnType.number
                              ? TextAlign.end
                              : TextAlign.start,
                        ),
                      ),
                    ),
                  DataColumn(label: Text(s.text('操作', 'Actions'))),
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
                                tableCellLabel(row.cells[column.id], s),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: column.type == TableColumnType.number
                                    ? TextAlign.end
                                    : TextAlign.start,
                                style: _isEmptyCell(row.cells[column.id])
                                    ? TextStyle(
                                        color:
                                            theme.colorScheme.onSurfaceVariant,
                                      )
                                    : null,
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
                              _SourceButton(
                                row: row,
                                onJump: onJumpToMessageId,
                              ),
                              _DeleteButton(row: row, onDelete: onDelete),
                            ],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

bool _isEmptyCell(Object? value) => value == null || value == '';

String tableCellLabel(Object? value, [NyxStrings? s]) => switch (value) {
  null => s?.text('未设置', 'Unset') ?? '未设置',
  '' => s?.text('空文本', 'Empty text') ?? '空文本',
  true => s?.text('是', 'Yes') ?? '是',
  false => s?.text('否', 'No') ?? '否',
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
      style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
      onPressed: () => onJump!(messageId),
      icon: const Icon(Icons.link, size: 18),
      label: Text(NyxStrings.tr(context, '来源消息', 'Source Message')),
    );
  }
}

class _DeleteButton extends StatelessWidget {
  const _DeleteButton({required this.row, required this.onDelete});

  final TableRowRecord row;
  final ValueChanged<TableRowRecord>? onDelete;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: NyxStrings.tr(context, '删除行', 'Delete Row'),
    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
    onPressed: onDelete == null ? null : () => onDelete!(row),
    icon: Icon(
      Icons.delete_outline,
      color: onDelete == null ? null : Theme.of(context).colorScheme.error,
    ),
  );
}
