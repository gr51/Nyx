// 提供表格 JSON 与 CSV 的粘贴导入和可复制导出弹窗。
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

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
      if (mounted) setState(() => _error = '无法导出表格');
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_input.text.trim().isEmpty) {
      setState(() => _error = '请粘贴要导入的数据');
      return;
    }
    if (widget.csv && _createNew && _tableName.text.trim().isEmpty) {
      setState(() => _error = '请输入新表名称');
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
        _error = widget.model.actionError ?? '无法导入表格';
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
      if (mounted) setState(() => _error = '无法复制，请手动选择文本');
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
    final border =
        theme.inputDecorationTheme.border ?? const OutlineInputBorder();
    final format = widget.csv ? 'CSV' : 'JSON';
    final action = widget.importing ? '导入' : '导出';
    final text = _export;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text('$action $format'),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.importing) ...[
                if (widget.csv && widget.table != null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('新建表格'),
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
                      ? '导入新表。同 ID 的现有表不会被覆盖。'
                      : _createNew
                      ? '按 CSV 表头新建文本列。导入时保留原始文本。'
                      : '合并到「${widget.table!.schema.name}」。遇到唯一值冲突会取消整次导入。',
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
                    decoration: const InputDecoration(
                      labelText: '新表名称',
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
                    hintText: '粘贴 $format',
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
            child: Text(widget.importing ? '取消' : '关闭'),
          ),
          if (widget.importing)
            FilledButton(
              onPressed: _busy ? null : _save,
              child: const Text('导入'),
            )
          else
            FilledButton(
              onPressed: text == null ? null : _copy,
              child: Text(_copied ? '已复制' : '复制'),
            ),
        ],
      ),
    );
  }
}
