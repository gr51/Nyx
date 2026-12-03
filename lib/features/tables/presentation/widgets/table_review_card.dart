// 呈现待审阅的表格提取草稿，并列出批准前可检查的具体变更。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/table_batch.dart';
import '../../domain/models/table_row.dart';
import '../../domain/models/table_schema.dart';
import '../view_models/tables_view_model.dart';
import 'table_rows_view.dart';

class TableReviewCard extends StatelessWidget {
  const TableReviewCard({
    super.key,
    required this.model,
    required this.draft,
    this.onJumpToMessageId,
  });

  final TablesViewModel model;
  final TableExtractionDraft draft;
  final ValueChanged<String>? onJumpToMessageId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = model.tableFor(draft.tableId)?.schema.name ?? '表格';
    final stale = model.isDraftStale(draft.id);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: const Icon(Icons.rate_review_outlined),
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          stale
              ? '${draft.operations.length} 项待复核'
              : '${draft.operations.length} 项待审阅',
          style: stale ? TextStyle(color: theme.colorScheme.error) : null,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _TableReviewDialog(
            model: model,
            draft: draft,
            onJumpToMessageId: onJumpToMessageId,
          ),
        ),
      ),
    );
  }
}

class _TableReviewDialog extends StatefulWidget {
  const _TableReviewDialog({
    required this.model,
    required this.draft,
    this.onJumpToMessageId,
  });

  final TablesViewModel model;
  final TableExtractionDraft draft;
  final ValueChanged<String>? onJumpToMessageId;

  @override
  State<_TableReviewDialog> createState() => _TableReviewDialogState();
}

class _TableReviewDialogState extends State<_TableReviewDialog> {
  bool _submitting = false;
  String? _error;

  Future<void> _approve() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final bool saved;
    try {
      saved = await widget.model.approveDraft(widget.draft.id);
    } on Object {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = widget.model.actionError ?? '无法提交草稿';
      });
      return;
    }
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _submitting = false;
        _error = widget.model.actionError ?? '无法提交草稿';
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.model,
    builder: (context, _) {
      final model = widget.model;
      final draft = widget.draft;
      final source = draft.sourceMessageId;
      final table = model.tableFor(draft.tableId);
      final sourceStale = model.isDraftStale(draft.id);
      final revisionStale = table?.revision != draft.expectedRevision;
      final stale = sourceStale || revisionStale;
      final steps = _preview(draft, table, stale: stale);
      final error = sourceStale
          ? '来源已变更，请丢弃草稿后重新提取。'
          : revisionStale
          ? '表格已变更，请丢弃草稿后重新提取。'
          : _error;
      final maxDialogHeight = (MediaQuery.sizeOf(context).height * 0.55).clamp(
        180.0,
        380.0,
      );
      return PopScope(
        canPop: !_submitting,
        child: AlertDialog(
          title: Text('审阅提取 · ${table?.schema.name ?? '表格'}'),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 440,
              maxHeight: maxDialogHeight,
            ),
            child: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (source != null && widget.onJumpToMessageId != null)
                    TextButton.icon(
                      onPressed: _submitting
                          ? null
                          : () {
                              Navigator.of(context).pop();
                              widget.onJumpToMessageId!(source);
                            },
                      icon: const Icon(Icons.link),
                      label: const Text('来源消息'),
                    ),
                  Semantics(
                    liveRegion: true,
                    child: error == null
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              error,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                  ),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: steps.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, index) {
                        return _DraftOperation(
                          index: index,
                          step: steps[index],
                          schema: table?.schema,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: _submitting ? null : () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
            TextButton(
              onPressed: model.writing || _submitting
                  ? null
                  : () {
                      model.discardDraft(draft.id);
                      Navigator.of(context).pop();
                    },
              child: const Text('丢弃'),
            ),
            FilledButton(
              onPressed: model.writing || _submitting || stale
                  ? null
                  : _approve,
              child: const Text('批准提交'),
            ),
          ],
        ),
      );
    },
  );
}

typedef _ReviewStep = ({
  TableBatchOp operation,
  Map<String, Object?> cells,
  Map<String, Object?>? previous,
});

List<_ReviewStep> _preview(
  TableExtractionDraft draft,
  TableDocument? table, {
  required bool stale,
}) {
  final rows = {
    if (!stale && table != null)
      for (final row in table.rows) row.rowId: row.cells,
  };
  final columns = table?.schema.columns ?? const <TableColumn>[];
  final result = <_ReviewStep>[];
  for (final op in draft.operations) {
    final id = op.rowId;
    final previous = rows[id];
    final cells = switch (op.kind) {
      TableBatchOpKind.insertRow => {
        for (final column in columns) column.id: column.defaultValue,
        ...op.cells,
      },
      TableBatchOpKind.deleteRow => previous ?? const <String, Object?>{},
      _ => op.cells,
    };
    result.add((operation: op, cells: cells, previous: previous));
    if (stale || id == null) continue;
    switch (op.kind) {
      case TableBatchOpKind.insertRow:
        rows[id] = cells;
      case TableBatchOpKind.updateCell:
      case TableBatchOpKind.updateRow:
        if (previous != null) rows[id] = {...previous, ...cells};
      case TableBatchOpKind.deleteRow:
        rows.remove(id);
    }
  }
  return result;
}

class _DraftOperation extends StatelessWidget {
  const _DraftOperation({
    required this.index,
    required this.step,
    required this.schema,
  });

  final int index;
  final _ReviewStep step;
  final TableSchema? schema;

  @override
  Widget build(BuildContext context) {
    final op = step.operation;
    final previousCells = step.previous;
    final type = switch (op.kind) {
      TableBatchOpKind.insertRow => '新增行',
      TableBatchOpKind.updateCell => '修改单元格',
      TableBatchOpKind.updateRow => '修改行',
      TableBatchOpKind.deleteRow => '删除行',
    };
    final names = {
      for (final column in schema?.columns ?? const <TableColumn>[])
        column.id: column.name,
    };
    final update =
        op.kind == TableBatchOpKind.updateCell ||
        op.kind == TableBatchOpKind.updateRow;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${index + 1}. $type',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (op.rowId case final id?) Text('行 ID：$id'),
          for (final entry in step.cells.entries)
            Text(
              '${names[entry.key] ?? entry.key}：'
              '${previousCells != null && update ? '${tableCellLabel(previousCells[entry.key])} → ' : ''}'
              '${tableCellLabel(entry.value)}',
            ),
        ],
      ),
    );
  }
}
