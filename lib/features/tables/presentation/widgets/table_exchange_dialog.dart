// 提供表格 JSON 与 CSV 的粘贴导入和可复制导出弹窗。
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/table_row.dart';
import '../view_models/tables_view_model.dart';

Future<void> showTableExchangeDialog(
  BuildContext context,
  TablesViewModel model, {
  required bool importing,
  required bool csv,
  TableDocument? table,
}) async {
  if (csv && !importing && table == null) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: !importing,
    builder: (_) => _TableExchangeDialog(
      model: model,
      importing: importing,
      csv: csv,
      table: table,
    ),
  );
}

class _TableExchangeDialog extends StatefulWidget {
  const _TableExchangeDialog({
    required this.model,
    required this.importing,
    required this.csv,
    required this.table,
  });

  final TablesViewModel model;
  final bool importing;
  final bool csv;
  final TableDocument? table;

  @override
  State<_TableExchangeDialog> createState() => _TableExchangeDialogState();
}

class _TableExchangeDialogState extends State<_TableExchangeDialog> {
  final _input = TextEditingController();
  final _tableName = TextEditingController();
  String? _export;
  String? _error;
  bool _busy = false;
  bool _copied = false;
  late bool _createNew = widget.table == null;

  @override
  void initState() {
    super.initState();
    if (!widget.importing) _loadExport();
  }

  Future<void> _loadExport() async {
    try {
      final text = widget.csv
          ? widget.model.exportCsv(widget.table!)
          : await widget.model.exportJson();
      if (!mounted) return;
      _input.text = text;
      setState(() => _export = text);
    } on Object {
      if (mounted) {
        setState(() => _error = NyxStrings.tr(context, '无法导出表格', 'Unable to export table'));
      }
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    final s = NyxStrings.of(context);
    if (_input.text.trim().isEmpty) {
      setState(() => _error = s.text('请粘贴要导入的数据', 'Please paste data to import'));
      return;
    }
    if (widget.csv && _createNew && _tableName.text.trim().isEmpty) {
      setState(() => _error = s.text('请输入新表名称', 'Please enter a name for the new table'));
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    final saved = !widget.csv
        ? await widget.model.importJson(_input.text)
        : _createNew
        ? await widget.model.importCsvAsNewTable(_input.text, _tableName.text)
        : await widget.model.importCsv(widget.table!, _input.text);
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _error = widget.model.actionError ??
            NyxStrings.tr(context, '无法导入表格', 'Unable to import table');
      });
    }
  }

  Future<void> _copy() async {
    final text = _export;
    if (text == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) setState(() => _copied = true);
    } on Object {
      if (mounted) {
        setState(
          () => _error = NyxStrings.tr(context, '无法复制，请手动选择文本', 'Unable to copy, please select text manually'),
        );
      }
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _tableName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    final border =
        theme.inputDecorationTheme.border ?? const OutlineInputBorder();
    final format = widget.csv ? 'CSV' : 'JSON';
    final action = widget.importing
        ? s.text('导入', 'Import')
        : s.text('导出', 'Export');
    final text = _export;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text('$action $format'),
        scrollable: true,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.importing) ...[
                if (widget.csv && widget.table != null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.text('新建表格', 'Create New Table')),
                    value: _createNew,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() {
                            _createNew = value;
                            _error = null;
                          }),
                  ),
                Text(
                  !widget.csv
                      ? s.text('导入新表。同 ID 的现有表不会被覆盖。', 'Imports new tables. Existing tables with the same ID will not be overwritten.')
                      : _createNew
                      ? s.text('按 CSV 表头新建文本列。导入时保留原始文本。', 'Creates text columns from CSV headers. Preserves raw text on import.')
                      : s.text(
                          '合并到「${widget.table!.schema.name}」。遇到唯一值冲突会取消整次导入。',
                          'Merges into "${widget.table!.schema.name}". Unique constraint conflicts cancel the entire import.',
                        ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (widget.csv && _createNew) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _tableName,
                    enabled: !_busy,
                    maxLength: 160,
                    decoration: InputDecoration(
                      labelText: s.text('新表名称', 'New Table Name'),
                      counterText: '',
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _input,
                  enabled: !_busy,
                  minLines: 4,
                  maxLines: 8,
                  decoration: InputDecoration(
                    border: border,
                    hintText: s.text('粘贴 $format', 'Paste $format'),
                  ),
                ),
              ] else if (text != null)
                TextField(
                  controller: _input,
                  readOnly: true,
                  minLines: 4,
                  maxLines: 10,
                  decoration: InputDecoration(border: border),
                )
              else if (_error == null)
                const Center(child: CircularProgressIndicator()),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(widget.importing ? s.cancel : s.close),
          ),
          if (widget.importing)
            FilledButton(
              onPressed: _busy ? null : _save,
              child: Text(s.importLabel),
            )
          else
            FilledButton(
              onPressed: text == null ? null : _copy,
              child: Text(
                _copied ? s.text('已复制', 'Copied') : s.text('复制', 'Copy'),
              ),
            ),
        ],
      ),
    );
  }
}
