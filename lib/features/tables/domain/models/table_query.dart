// 定义行查询条件、稳定排序和持久化后的表格变更事件。
import 'table_row.dart';

final class TableQuery {
  TableQuery({
    Map<String, Object?> whereEquals = const {},
    this.searchText = '',
    this.limit,
    this.offset = 0,
    this.sortByColumn,
    this.descending = false,
  }) : whereEquals = Map.unmodifiable(whereEquals);

  final Map<String, Object?> whereEquals;
  final String searchText;
  final int? limit;
  final int offset;
  final String? sortByColumn;
  final bool descending;

  List<TableRowRecord> apply(TableDocument table) {
    if (offset < 0 || (limit != null && limit! < 0)) {
      throw const FormatException('分页范围无效');
    }
    for (final entry in whereEquals.entries) {
      table.schema.column(entry.key).validateType(entry.value);
    }
    final sortKey = sortByColumn;
    if (sortKey != null) table.schema.column(sortKey);
    final needle = searchText.trim().toLowerCase();
    final rows = [
      for (final row in table.rows)
        if (whereEquals.entries.every((e) => row.cells[e.key] == e.value) &&
            (needle.isEmpty ||
                row.cells.values.any(
                  (value) =>
                      value != null &&
                      value.toString().toLowerCase().contains(needle),
                )))
          row,
    ];
    if (sortKey != null) {
      rows.sort((a, b) {
        final first = a.cells[sortKey];
        final second = b.cells[sortKey];
        if (first == null && second != null) return 1;
        if (first != null && second == null) return -1;
        final order = switch (first) {
          String value => value.compareTo(second as String),
          num value => value.compareTo(second as num),
          bool value => (value ? 1 : 0).compareTo(second == true ? 1 : 0),
          _ => 0,
        };
        if (order != 0) return descending ? -order : order;
        return a.rowId.compareTo(b.rowId);
      });
    }
    final page = rows.skip(offset);
    return List.unmodifiable(limit == null ? page : page.take(limit!));
  }
}

enum TableChangeKind {
  created,
  rowInserted,
  rowUpdated,
  rowDeleted,
  batch,
  imported,
  undone,
}

final class TableChangeEvent {
  TableChangeEvent({
    required this.sessionId,
    required this.tableId,
    required this.revision,
    required this.kind,
    Iterable<String> affectedRowIds = const [],
  }) : affectedRowIds = List.unmodifiable(affectedRowIds);

  final String sessionId;
  final String tableId;
  final int revision;
  final TableChangeKind kind;
  final List<String> affectedRowIds;
}
