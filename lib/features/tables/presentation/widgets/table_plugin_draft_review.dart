// 展示插件表格草稿的逐项变更，提交审批并保留错误重试与取消行为。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/table_batch.dart';
import '../../domain/models/table_row.dart';
import '../../domain/repositories/table_repository.dart';

class TablePluginDraftReview extends StatefulWidget {
  const TablePluginDraftReview({
    super.key,
    required this.snapshot,
    required this.draft,
    required this.submit,
  });

  final TableDocument snapshot;
  final TableExtractionDraft draft;
  final Future<TableDocument> Function() submit;

  @override
  State<TablePluginDraftReview> createState() => _TablePluginDraftReviewState();
}

class _TablePluginDraftReviewState extends State<TablePluginDraftReview> {
  bool _submitting = false;
  String? _error;

  Future<void> _approve() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final saved = await widget.submit();
      if (mounted) Navigator.pop(context, saved);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = error is TableRepositoryException
            ? error.message
            : NyxStrings.tr(context, '无法提交草稿，请取消后重新提取', 'Unable to submit draft. Cancel and extract again.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final snapshot = widget.snapshot;
    final names = {
      for (final column in snapshot.schema.columns) column.id: column.name,
    };
    final previous = {for (final row in snapshot.rows) row.rowId: row.cells};
    final steps =
        <
          ({
            TableBatchOp operation,
            Map<String, Object?>? before,
            Map<String, Object?> after,
          })
        >[];
    for (final op in widget.draft.operations) {
      final before = previous[op.rowId];
      final after = switch (op.kind) {
        TableBatchOpKind.insertRow => snapshot.schema.prepareCells(
          op.cells,
          useDefaults: true,
        ),
        TableBatchOpKind.updateCell || TableBatchOpKind.updateRow =>
          <String, Object?>{...?before, ...op.cells},
        TableBatchOpKind.deleteRow => const <String, Object?>{},
      };
      steps.add((operation: op, before: before, after: after));
      if (op.kind == TableBatchOpKind.deleteRow) {
        previous.remove(op.rowId);
      } else {
        previous[op.rowId!] = after;
      }
    }
    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
        title: Text(
          s.text(
            '审阅提取 · ${snapshot.schema.name}',
            'Review Extraction · ${snapshot.schema.name}',
          ),
        ),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                s.text(
                  '${widget.draft.operations.length} 项变更 · 修订 ${widget.draft.expectedRevision}',
                  '${widget.draft.operations.length} changes · Rev ${widget.draft.expectedRevision}',
                ),
              ),
              if (widget.draft.sourceMessageId case final source?)
                Text(
                  s.text(
                    '来源：$source · 候选 ${widget.draft.sourceSwipeIndex ?? 0}',
                    'Source: $source · Swipe ${widget.draft.sourceSwipeIndex ?? 0}',
                  ),
                ),
              for (final (index, step) in steps.indexed) ...[
                const SizedBox(height: 12),
                Text(
                  '${index + 1}. ${switch (step.operation.kind) {
                    TableBatchOpKind.insertRow => s.text('新增行', 'Insert Row'),
                    TableBatchOpKind.updateCell => s.text('修改单元格', 'Update Cell'),
                    TableBatchOpKind.updateRow => s.text('修改行', 'Update Row'),
                    TableBatchOpKind.deleteRow => s.text('删除行', 'Delete Row'),
                  }} · ${step.operation.rowId}',
                ),
                if (step.operation.kind == TableBatchOpKind.deleteRow)
                  for (final cell
                      in (step.before ?? const <String, Object?>{}).entries)
                    Text(
                      '${names[cell.key] ?? cell.key}${s.text('：', ': ')}${cell.value ?? s.text('空', 'Empty')}',
                    ),
                for (final cell in step.after.entries)
                  Text(
                    '${names[cell.key] ?? cell.key}${s.text('：', ': ')}'
                    '${step.before != null ? '${step.before?[cell.key] ?? s.text('空', 'Empty')} → ' : ''}'
                    '${cell.value ?? s.text('空', 'Empty')}',
                  ),
              ],
              if (_error case final error?) ...[
                const SizedBox(height: 12),
                Text(error),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _submitting ? null : () => Navigator.pop(context),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: _submitting ? null : _approve,
            child: Text(
              _submitting
                  ? s.text('提交中…', 'Submitting...')
                  : s.text('批准并提交', 'Approve & Commit'),
            ),
          ),
        ],
      ),
    );
  }
}
