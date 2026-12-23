// 组装会话表格管理页、审阅与编辑入口，并将消息定位交回调用方。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_action_sheet.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';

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
  final _searchController = TextEditingController();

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
      _searchController.clear();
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
    _searchController.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _delete(TableDocument table, TableRowRecord row) async {
    final model = _model;
    if (await confirmDelete(context, NyxStrings.tr(context, '这行数据', 'this row')) &&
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
  ) {
    final s = NyxStrings.of(context);
    return [
      IconButton(
        tooltip: s.text('新建表格', 'New Table'),
        onPressed: locked ? null : () => showCreateTableDialog(context, model),
        icon: const Icon(Icons.add),
      ),
      IconButton(
        tooltip: s.text('导入与导出', 'Import & Export'),
        icon: const Icon(Icons.swap_horiz_rounded),
        onPressed: locked
            ? null
            : () async {
                final action = await showNyxActionSheet<_ExchangeAction>(
                  context: context,
                  title: s.text('导入与导出表格', 'Import & Export Tables'),
                  actions: [
                    NyxSheetAction(
                      value: _ExchangeAction.importJson,
                      label: s.text('导入 JSON', 'Import JSON'),
                      icon: Icons.file_download_outlined,
                    ),
                    NyxSheetAction(
                      value: _ExchangeAction.exportJson,
                      label: s.text('导出会话 JSON', 'Export Session JSON'),
                      icon: Icons.file_upload_outlined,
                      enabled: model.tables.isNotEmpty,
                    ),
                    NyxSheetAction(
                      value: _ExchangeAction.importCsv,
                      label: s.text('导入 CSV', 'Import CSV'),
                      icon: Icons.table_view_outlined,
                    ),
                    NyxSheetAction(
                      value: _ExchangeAction.exportCsv,
                      label: s.text('导出当前表 CSV', 'Export Current Table CSV'),
                      icon: Icons.download_outlined,
                      enabled: selected != null,
                    ),
                  ],
                );
                if (action == null ||
                    !context.mounted ||
                    !identical(model, _model)) {
                  return;
                }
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
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final s = NyxStrings.of(context);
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
                      s.text(
                        '结构化记忆表格 · 随本会话保存并按需注入',
                        'Structured memory tables · saved with this session and injected on demand',
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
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
        title: s.text('记忆表格', 'Memory Tables'),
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
    final s = NyxStrings.of(context);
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
                if (error != null) ...[
                  NyxNoticeBanner(
                    message: error,
                    actions: [
                      if (model.readError != null)
                        TextButton(
                          onPressed: model.load,
                          child: Text(s.text('重新加载', 'Reload')),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                if (table != null) ...[
                  NyxSelectField<String>(
                    label: s.text('当前表格', 'Current Table'),
                    value: table.tableId,
                    enabled: !model.writing,
                    options: [
                      for (final item in model.tables)
                        NyxSelectOption<String>(
                          value: item.tableId,
                          label: item.schema.name,
                        ),
                    ],
                    onChanged: model.writing ? null : model.selectTable,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _searchController,
                    textInputAction: TextInputAction.search,
                    onChanged: (value) {
                      model.setSearch(value);
                      setState(() {});
                    },
                    decoration: InputDecoration(
                      hintText: s.text('搜索表格内容', 'Search table content'),
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: s.text('清空搜索', 'Clear search'),
                              onPressed: () {
                                _searchController.clear();
                                model.setSearch('');
                                setState(() {});
                              },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            ),
                      border:
                          theme.inputDecorationTheme.border ??
                          const OutlineInputBorder(),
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
                        label: Text(s.text('添加行', 'Add Row')),
                      ),
                      if (model.canUndoLastCommit)
                        IconButton.filledTonal(
                          tooltip: s.text('撤销最近一次表格提交', 'Undo last table commit'),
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
                          label: Text(
                            model.extracting
                                ? s.text('正在提取…', 'Extracting...')
                                : s.text('提取数据', 'Extract Data'),
                          ),
                        ),
                    ],
                  ),
                ] else if (model.readError == null)
                  SizedBox(
                    width: double.infinity,
                    child: Card(
                      child: NyxEmptyNote(
                        s.text('暂无表格', 'No tables yet'),
                        hint: s.text('点击右上角 + 新建表格或导入 JSON', 'Tap + in the top right to create a table or import JSON'),
                        padding: const EdgeInsets.all(20),
                      ),
                    ),
                  ),
                if (drafts.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 16, bottom: 8),
                    child: Text(
                      s.text('待审阅提取 · ${drafts.length}', 'Pending Review · ${drafts.length}'),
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
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            sliver: SliverToBoxAdapter(
              child: Card(
                child: NyxEmptyNote(
                  table.rows.isEmpty
                      ? s.text('此表还没有数据。', 'This table has no data yet.')
                      : s.text('没有符合搜索条件的行。', 'No rows match the search.'),
                  hint: table.rows.isEmpty
                      ? s.text('点击「添加行」录入第一条数据', 'Tap "Add Row" to enter the first row')
                      : null,
                  padding: const EdgeInsets.all(20),
                ),
              ),
            ),
          ),
        if (table != null && rows.isNotEmpty) ...[
          SliverPadding(
            padding: horizontal,
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      s.text('${model.filteredCount} 行', '${model.filteredCount} rows'),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (model.pageCount > 1) ...[
                    IconButton(
                      tooltip: s.text('上一页', 'Previous Page'),
                      onPressed: model.page == 0
                          ? null
                          : () => model.setPage(model.page - 1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text('${model.page + 1} / ${model.pageCount}'),
                    IconButton(
                      tooltip: s.text('下一页', 'Next Page'),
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
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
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
