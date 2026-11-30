// 组装会话表格管理页、审阅与编辑入口，并将消息定位交回调用方。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';

import '../../domain/models/table_approval.dart';
import '../../domain/models/table_row.dart';
import '../../domain/models/table_schema.dart';
import '../../domain/repositories/table_repository.dart';
import '../view_models/tables_view_model.dart';
import '../widgets/table_edit_dialogs.dart';
import '../widgets/table_exchange_dialog.dart';
import '../widgets/table_review_card.dart';
import '../widgets/table_rows_view.dart';

class TablesPage extends StatefulWidget {
  const TablesPage({
    super.key,
    required this.repository,
    required this.sessionId,
    this.extractor,
    this.captureApprovalGuard,
    this.onJumpToMessageId,
    this.sourceChanges,
    this.embedded = false,
  });

  final TableRepository repository;
  final String sessionId;
  final TableExtractor? extractor;
  final TableApprovalGuard? Function(TableDocument snapshot)?
  captureApprovalGuard;
  final ValueChanged<String>? onJumpToMessageId;
  final Stream<TableSourceChange>? sourceChanges;
  final bool embedded;

  @override
  State<TablesPage> createState() => _TablesPageState();
}

enum _ExchangeAction { importJson, exportJson, importCsv, exportCsv }

class _TablesPageState extends State<TablesPage> {
  late TablesViewModel _model;

  @override
  void initState() {
    super.initState();
    _bindModel();
  }

  @override
  void didUpdateWidget(covariant TablesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId ||
        !identical(oldWidget.repository, widget.repository) ||
        !identical(oldWidget.extractor, widget.extractor) ||
        !identical(oldWidget.captureApprovalGuard, widget.captureApprovalGuard) ||
        !identical(oldWidget.sourceChanges, widget.sourceChanges)) {
      _model.dispose();
      _bindModel();
    }
  }

  void _bindModel() {
    _model = TablesViewModel(
      widget.repository,
      sessionId: widget.sessionId,
      sourceChanges: widget.sourceChanges,
      extractor: widget.extractor,
      captureApprovalGuard: widget.captureApprovalGuard,
    );
    unawaited(_model.load());
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _delete(TableDocument table, TableRowRecord row) async {
    final model = _model;
    if (await confirmDelete(context, '这行数据') &&
        mounted &&
        identical(model, _model)) {
      await model.deleteRow(table, row.rowId);
    }
  }

  List<Widget> _actions(
    BuildContext context,
    TablesViewModel model,
    TableDocument? selected,
    bool locked,
  ) => [
    IconButton(
      tooltip: '新建表格',
      onPressed: locked ? null : () => showCreateTableDialog(context, model),
      icon: const Icon(Icons.add),
    ),
    PopupMenuButton<_ExchangeAction>(
      tooltip: '导入与导出',
      enabled: !locked,
      onSelected: (action) {
        if (!mounted || !identical(model, _model)) return;
        showTableExchangeDialog(
          context,
          model,
          importing:
              action == _ExchangeAction.importJson ||
              action == _ExchangeAction.importCsv,
          csv:
              action == _ExchangeAction.importCsv ||
              action == _ExchangeAction.exportCsv,
          table: selected,
        );
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: _ExchangeAction.importJson,
          child: Text('导入 JSON'),
        ),
        PopupMenuItem(
          value: _ExchangeAction.exportJson,
          enabled: model.tables.isNotEmpty,
          child: const Text('导出会话 JSON'),
        ),
        const PopupMenuItem(
          value: _ExchangeAction.importCsv,
          child: Text('导入 CSV'),
        ),
        PopupMenuItem(
          value: _ExchangeAction.exportCsv,
          enabled: selected != null,
          child: const Text('导出当前表 CSV'),
        ),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final model = _model;
      final selected = model.selectedTable;
      final locked = model.writing || model.loading;
      final body = model.loading
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, constraints) => _buildContent(
                context,
                model,
                selected,
                grid: constraints.maxWidth >= 680,
              ),
            );
      final actions = _actions(context, model, selected, locked);
      if (widget.embedded) {
        final theme = Theme.of(context);
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '结构化记忆表格 · 随本会话保存并按需注入',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  ...actions,
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(child: body),
          ],
        );
      }
      return NyxPageScaffold(
        title: '记忆表格',
        actions: actions,
        body: body,
      );
    },
  );

  Widget _buildContent(
    BuildContext context,
    TablesViewModel model,
    TableDocument? table, {
    required bool grid,
  }) {
    final rows = model.visibleRows.toList();
    final drafts = model.drafts;
    final error = model.actionError ?? model.readError;
    final theme = Theme.of(context);
    final jump = widget.onJumpToMessageId;
    final TableCellPressed? edit = model.writing || table == null
        ? null
        : (TableRowRecord row, TableColumn column) {
            showTableRowEditor(context, model, table, row: row, column: column);
          };
    final ValueChanged<TableRowRecord>? delete = model.writing || table == null
        ? null
        : (row) => unawaited(_delete(table, row));
    const horizontal = EdgeInsets.symmetric(horizontal: 16);
    return CustomScrollView(
      key: ObjectKey(model),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (error != null)
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(
                        error,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                      if (model.readError != null)
                        TextButton(
                          onPressed: model.load,
                          child: const Text('重新加载'),
                        ),
                    ],
                  ),
                if (table != null) ...[
                  InputDecorator(
                    decoration: const InputDecoration(
                      labelText: '当前表格',
                      border: OutlineInputBorder(),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: table.tableId,
                        isDense: true,
                        isExpanded: true,
                        items: [
                          for (final item in model.tables)
                            DropdownMenuItem(
                              value: item.tableId,
                              child: Text(
                                item.schema.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: model.writing
                            ? null
                            : (value) {
                                if (value != null) model.selectTable(value);
                              },
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    onChanged: model.setSearch,
                    decoration: const InputDecoration(
                      hintText: '搜索表格内容',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: model.writing
                            ? null
                            : () => showTableRowEditor(context, model, table),
                        icon: const Icon(Icons.add),
                        label: const Text('添加行'),
                      ),
                      if (model.canUndoLastCommit)
                        IconButton.filledTonal(
                          tooltip: '撤销最近一次表格提交',
                          onPressed: model.writing
                              ? null
                              : model.undoLastCommit,
                          icon: const Icon(Icons.undo),
                        ),
                      if (widget.extractor != null && model.canExtract)
                        OutlinedButton.icon(
                          onPressed: model.writing || model.extracting
                              ? null
                              : model.extractSelected,
                          icon: const Icon(Icons.auto_awesome_outlined),
                          label: Text(model.extracting ? '正在提取…' : '提取数据'),
                        ),
                    ],
                  ),
                ] else if (model.readError == null)
                  const Text('暂无表格。可以新建表格或导入 JSON。'),
                if (drafts.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 16, bottom: 8),
                    child: Text(
                      '待审阅提取 · ${drafts.length}',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (drafts.isNotEmpty)
          SliverPadding(
            padding: horizontal,
            sliver: SliverList.builder(
              itemCount: drafts.length,
              itemBuilder: (context, index) => TableReviewCard(
                key: ValueKey(drafts[index].id),
                model: model,
                draft: drafts[index],
                onJumpToMessageId: jump,
              ),
            ),
          ),
        if (table != null && rows.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            sliver: SliverToBoxAdapter(
              child: Text(table.rows.isEmpty ? '此表还没有数据。' : '没有符合搜索条件的行。'),
            ),
          ),
        if (table != null && rows.isNotEmpty) ...[
          SliverPadding(
            padding: horizontal,
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  Expanded(child: Text('${model.filteredCount} 行')),
                  if (model.pageCount > 1) ...[
                    IconButton(
                      tooltip: '上一页',
                      onPressed: model.page == 0
                          ? null
                          : () => model.setPage(model.page - 1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text('${model.page + 1} / ${model.pageCount}'),
                    IconButton(
                      tooltip: '下一页',
                      onPressed: model.page + 1 >= model.pageCount
                          ? null
                          : () => model.setPage(model.page + 1),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
            sliver: grid
                ? SliverToBoxAdapter(
                    child: TableRowsGrid(
                      key: ValueKey(table.tableId),
                      rows: rows,
                      columns: table.schema.columns,
                      onCellPressed: edit,
                      onDelete: delete,
                      onJumpToMessageId: jump,
                    ),
                  )
                : SliverList.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, index) => TableRowCard(
                      key: ValueKey(rows[index].rowId),
                      row: rows[index],
                      columns: table.schema.columns,
                      onCellPressed: edit,
                      onDelete: delete,
                      onJumpToMessageId: jump,
                    ),
                  ),
          ),
        ],
      ],
    );
  }
}
