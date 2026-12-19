// 提供新建表、添加行与单元格编辑弹窗，并保留提交失败时的输入。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/table_row.dart';
import '../../domain/models/table_schema.dart';
import '../../domain/services/table_exchange_codec.dart';
import '../../domain/services/table_preset_schemas.dart';
import '../view_models/tables_view_model.dart';

Future<void> showCreateTableDialog(
  BuildContext context,
  TablesViewModel model,
) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _CreateTableDialog(model: model),
  );
}

Future<void> showTableRowEditor(
  BuildContext context,
  TablesViewModel model,
  TableDocument table, {
  TableRowRecord? row,
  TableColumn? column,
}) async {
  assert((row == null) == (column == null));
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _TableRowEditor(model: model, table: table, row: row, column: column),
  );
}

String _typeLabel(TableColumnType type, NyxStrings s) => switch (type) {
  TableColumnType.text => s.text('文本', 'Text'),
  TableColumnType.number => s.text('数字', 'Number'),
  TableColumnType.boolean => s.text('布尔值', 'Boolean'),
};

String _presetLabel(TableSchema preset, NyxStrings s) => s.text(
  preset.name,
  switch (preset.id) {
    'characters' => 'Character Profiles & Affection',
    'inventory' => 'Inventory & Equipment',
    'relationships' => 'Relationships',
    'quests' => 'Quests & Goals',
    'factions' => 'Factions',
    'timeline' => 'Story Timeline',
    'events' => 'Story Events',
    _ => preset.name,
  },
);

String _tableEditorError(String message, NyxStrings s) {
  if (!s.isEnglish) return message;
  if (message.startsWith('会话表格数据损坏')) return 'Session table data is corrupted';
  if (message.startsWith('无法读取会话表格')) return 'Unable to read session tables';
  if (message.startsWith('无法保存会话表格')) return 'Unable to save session tables';
  if (message.startsWith('会话表格总大小')) {
    return 'The total size of session tables cannot exceed 1 MiB';
  }
  if (message.startsWith('行 ID 已存在或内容已修改')) {
    return 'The row ID already exists or its contents have changed';
  }
  if (message.startsWith('表格已变更')) {
    return 'The table has changed. Reopen it to continue editing.';
  }
  if (message.startsWith('来源、会话或授权已变更')) {
    return 'The source, chat, or approval has changed. Extract again and review the draft.';
  }
  if (message.startsWith('表格提交内容已变更')) {
    return 'The table content has changed since submission and cannot be safely undone';
  }
  if (message.startsWith('表格已在提交后变更')) {
    return 'The table changed after submission and cannot be safely undone';
  }
  if (message.startsWith('没有可撤销的表格提交')) {
    return 'There is no table submission to undo';
  }
  if (message.startsWith('导入的表 ID 重复或已存在')) {
    return 'Imported table IDs are duplicated or already exist; no tables were imported';
  }
  if (message.startsWith('行 ID 重复：')) {
    return 'Duplicate row ID: ${message.substring('行 ID 重复：'.length)}';
  }
  if (message.startsWith('表 ID 已存在')) return 'Table ID already exists';
  if (message.startsWith('列 ID 重复：')) {
    return 'Duplicate column ID: ${message.substring('列 ID 重复：'.length)}';
  }
  if (message.startsWith('列不存在：')) {
    return 'Column not found: ${message.substring('列不存在：'.length)}';
  }
  if (message.startsWith('“') && message.endsWith('”不能为空')) {
    return '${message.substring(1, message.length - '”不能为空'.length)} cannot be empty';
  }
  if (message.startsWith('“') && message.endsWith('”的值与列类型不符')) {
    return 'The value for ${message.substring(1, message.length - '”的值与列类型不符'.length)} does not match the column type';
  }
  if (message.startsWith('“') && message.endsWith('”的值必须唯一')) {
    return '${message.substring(1, message.length - '”的值必须唯一'.length)} must be unique';
  }
  return switch (message) {
    '表 ID 或修订号无效' => 'Invalid table ID or revision',
    '修订号无效' => 'Invalid revision',
    '没有要更新的列' => 'No columns to update',
    '导入的表格必须来自同一会话' => 'Imported tables must belong to the same chat',
    '每张表须有 1 至 64 列' => 'Each table must have 1 to 64 columns',
    '表 ID 无效' => 'Invalid table ID',
    '列 ID 无效' => 'Invalid column ID',
    '列名 无效' => 'Invalid column name',
    '表名 无效' => 'Invalid table name',
    '主键列不存在' => 'Primary key column not found',
    '提示词模板、深度或字节预算无效' =>
      'Prompt template, depth, or byte budget is invalid',
    '表格数据格式无效' => 'Invalid table data format',
    '无法读取表格撤销回执' => 'Unable to read the table undo receipt',
    '无法更新表格撤销回执' => 'Unable to update the table undo receipt',
    '撤销回执已变更' => 'The undo receipt has changed',
    '表格撤销回执损坏' => 'The table undo receipt is corrupted',
    '无法保存表格' => 'Unable to save table',
    '无法新建表格' => 'Unable to create table',
    '无法保存这行数据' => 'Unable to save this row',
    '行不存在' => 'Row not found',
    '表不存在' => 'Table not found',
    _ => message,
  };
}

class _CreateTableDialog extends StatefulWidget {
  const _CreateTableDialog({required this.model});

  final TablesViewModel model;

  @override
  State<_CreateTableDialog> createState() => _CreateTableDialogState();
}

class _CreateTableDialogState extends State<_CreateTableDialog> {
  final _id = TextEditingController(text: newOpaqueId());
  final _name = TextEditingController();
  final _promptTemplate = TextEditingController(
    text: '{{tableName}}\n{{rows}}',
  );
  late List<_NewColumn> _columns;
  bool _columnsInitialized = false;
  String? _primaryKey;
  String? _error;
  bool _showSettings = false;
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_columnsInitialized) {
      _columns = [
        _NewColumn(name: NyxStrings.of(context).text('内容', 'Content')),
      ];
      _columnsInitialized = true;
    }
  }

  @override
  void dispose() {
    _id.dispose();
    _name.dispose();
    _promptTemplate.dispose();
    for (final column in _columns) {
      column.name.dispose();
    }
    super.dispose();
  }

  void _applyPreset(TableSchema preset) {
    if (_saving) return;
    final previousColumns = List<_NewColumn>.of(_columns);
    final existingIds = {
      for (final table in widget.model.tables) table.tableId,
    };
    var id = preset.id;
    for (var suffix = 2; existingIds.contains(id); suffix++) {
      id = '${preset.id}_$suffix';
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _id.text = id;
      _name.text = preset.name;
      _promptTemplate.text = preset.promptTemplate;
      _primaryKey = preset.primaryKeyColumn;
      _columns
        ..clear()
        ..addAll([
          for (final column in preset.columns)
            _NewColumn(
              id: column.id,
              name: column.name,
              type: column.type,
              defaultValue: column.defaultValue,
              required: column.required,
              unique: column.unique,
            ),
        ]);
      _showSettings = true;
      _error = null;
    });
    // 旧输入框卸载后再释放控制器，重复套用也不复用旧列的编辑状态。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final column in previousColumns) {
        column.name.dispose();
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final schema = TableSchema(
      id: _id.text.trim(),
      name: _name.text.trim(),
      primaryKeyColumn: _primaryKey,
      promptTemplate: _promptTemplate.text,
      columns: [
        for (final column in _columns)
          TableColumn(
            id: column.id,
            name: column.name.text.trim(),
            type: column.type,
            defaultValue: column.defaultValue,
            required: column.required,
            unique: column.unique,
          ),
      ],
    );
    try {
      schema.validate();
    } on FormatException catch (error) {
      final s = NyxStrings.of(context);
      setState(() => _error = _tableEditorError(error.message, s));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final saved = await widget.model.createTable(schema);
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = _tableEditorError(
          widget.model.actionError ??
              NyxStrings.tr(context, '无法新建表格', 'Unable to create table'),
          NyxStrings.of(context),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(s.text('新建表格', 'New Table')),
        scrollable: true,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SizedBox(
            width: double.maxFinite,
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.text('快速套用预设', 'Quick Presets'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final preset in TablePresetSchemas.all)
                    ActionChip(
                      label: Text(_presetLabel(preset, s)),
                      visualDensity: VisualDensity.standard,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      onPressed: _saving ? null : () => _applyPreset(preset),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _name,
                autofocus: true,
                enabled: !_saving,
                decoration: InputDecoration(labelText: s.text('表名', 'Table Name')),
              ),
              for (final column in _columns)
                Padding(
                  key: ObjectKey(column),
                  padding: const EdgeInsets.only(top: 12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: column.name,
                          enabled: !_saving,
                          decoration: InputDecoration(
                            labelText: s.text('列名', 'Column Name'),
                            suffixIcon: _columns.length == 1
                                ? null
                                : IconButton(
                                    tooltip: s.text(
                                      '移除第 ${_columns.indexOf(column) + 1} 列',
                                      'Remove column ${_columns.indexOf(column) + 1}',
                                    ),
                                    onPressed: _saving
                                        ? null
                                        : () {
                                            setState(() {
                                              _columns.remove(column);
                                              if (_primaryKey == column.id) {
                                                _primaryKey = null;
                                              }
                                            });
                                            WidgetsBinding.instance
                                                .addPostFrameCallback(
                                                  (_) => column.name.dispose(),
                                                );
                                          },
                                    icon: const Icon(Icons.close),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        NyxSelectField<TableColumnType>(
                          label: s.text('列类型', 'Column Type'),
                          dense: true,
                          value: column.type,
                          enabled: !_saving,
                          options: [
                            for (final type in TableColumnType.values)
                              NyxSelectOption<TableColumnType>(
                                value: type,
                                label: _typeLabel(type, s),
                              ),
                          ],
                          onChanged: _saving
                              ? null
                              : (value) {
                                  setState(() {
                                    if (column.type != value) {
                                      column.type = value;
                                      column.defaultValue = null;
                                    }
                                  });
                                },
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            NyxOptionChip(
                              label: s.text('必填', 'Required'),
                              compact: true,
                              selected:
                                  column.required || _primaryKey == column.id,
                              onTap: _saving || _primaryKey == column.id
                                  ? null
                                  : () => setState(
                                      () => column.required = !column.required,
                                    ),
                            ),
                            NyxOptionChip(
                              label: s.text('唯一', 'Unique'),
                              compact: true,
                              selected: column.unique || _primaryKey == column.id,
                              onTap: _saving || _primaryKey == column.id
                                  ? null
                                  : () => setState(
                                      () => column.unique = !column.unique,
                                    ),
                            ),
                            NyxOptionChip(
                              label: s.text('主键', 'Primary Key'),
                              compact: true,
                              selected: _primaryKey == column.id,
                              onTap: _saving
                                  ? null
                                  : () => setState(() {
                                      _primaryKey = _primaryKey == column.id
                                          ? null
                                          : column.id;
                                    }),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _saving || _columns.length >= 64
                    ? null
                    : () => setState(() => _columns.add(_NewColumn())),
                icon: const Icon(Icons.add),
                label: Text(s.text('添加列', 'Add Column')),
              ),
              TextButton.icon(
                onPressed: _saving
                    ? null
                    : () => setState(() => _showSettings = !_showSettings),
                icon: Icon(_showSettings ? Icons.expand_less : Icons.expand_more),
                label: Text(s.text('表 ID 与提示词', 'Table ID & Prompt')),
              ),
              if (_showSettings) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _id,
                  enabled: !_saving,
                  decoration: InputDecoration(labelText: s.text('表 ID', 'Table ID')),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _promptTemplate,
                  enabled: !_saving,
                  minLines: 3,
                  maxLines: 6,
                  decoration: InputDecoration(
                    labelText: s.text('提示词模板', 'Prompt Template'),
                    helperText: s.text(
                      '可用：{{tableId}}、{{tableName}}、{{columns}}、{{rows}}',
                      'Available: {{tableId}}, {{tableName}}, {{columns}}, {{rows}}',
                    ),
                    helperMaxLines: 2,
                  ),
                ),
              ],
              _DialogError(
                _error == null ? null : _tableEditorError(_error!, s),
              ),
            ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(s.text('创建', 'Create')),
          ),
        ],
      ),
    );
  }
}

final class _NewColumn {
  _NewColumn({
    String? id,
    String? name,
    this.type = TableColumnType.text,
    this.defaultValue,
    this.required = false,
    this.unique = false,
  }) : id = id ?? newOpaqueId(),
       name = TextEditingController(text: name);

  final String id;
  final TextEditingController name;
  TableColumnType type;
  Object? defaultValue;
  bool required;
  bool unique;
}

class _TableRowEditor extends StatefulWidget {
  const _TableRowEditor({
    required this.model,
    required this.table,
    required this.row,
    required this.column,
  });

  final TablesViewModel model;
  final TableDocument table;
  final TableRowRecord? row;
  final TableColumn? column;

  @override
  State<_TableRowEditor> createState() => _TableRowEditorState();
}

class _TableRowEditorState extends State<_TableRowEditor> {
  late final List<_CellInput> _inputs;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final column = widget.column;
    final row = widget.row;
    _inputs = [
      for (final item
          in column == null ? widget.table.schema.columns : [column])
        _CellInput(
          item,
          row == null ? item.defaultValue : row.cells[item.id],
          required:
              item.required || widget.table.schema.primaryKeyColumn == item.id,
        ),
    ];
  }

  @override
  void dispose() {
    for (final input in _inputs) {
      input.controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final cells = <String, Object?>{};
    try {
      for (final input in _inputs) {
        final value = input.value;
        input.column.validateValue(value, primaryKey: input.required);
        cells[input.column.id] = value;
      }
    } on FormatException catch (error) {
      final s = NyxStrings.of(context);
      setState(() => _error = _tableEditorError(error.message, s));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final row = widget.row;
    final saved = row == null
        ? await widget.model.insertRow(widget.table, cells)
        : await widget.model.editCell(
            widget.table,
            row.rowId,
            widget.column!.id,
            cells[widget.column!.id],
          );
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = _tableEditorError(
          widget.model.actionError ??
              NyxStrings.tr(context, '无法保存这行数据', 'Unable to save this row'),
          NyxStrings.of(context),
        );
      });
    }
  }

  Widget _field(_CellInput input, NyxStrings s) {
    final column = input.column;
    final label = input.required
        ? s.text('${column.name}（必填）', '${column.name} (Required)')
        : column.name;
    if (column.type == TableColumnType.boolean) {
      return NyxSelectField<_BooleanInput>(
        label: label,
        dense: true,
        value: input.boolean,
        enabled: !_saving,
        options: [
          if (!input.required || input.boolean == _BooleanInput.unset)
            NyxSelectOption<_BooleanInput>(
              value: _BooleanInput.unset,
              label: s.text('未设置', 'Unset'),
              enabled: !input.required,
            ),
          NyxSelectOption<_BooleanInput>(
            value: _BooleanInput.yes,
            label: s.text('是', 'Yes'),
          ),
          NyxSelectOption<_BooleanInput>(
            value: _BooleanInput.no,
            label: s.text('否', 'No'),
          ),
        ],
        onChanged: _saving
            ? null
            : (value) => setState(() => input.boolean = value),
      );
    }
    final isText = column.type == TableColumnType.text;
    return TextField(
      controller: input.controller,
      enabled: !_saving,
      autofocus: _inputs.length == 1,
      keyboardType: isText
          ? TextInputType.multiline
          : const TextInputType.numberWithOptions(decimal: true, signed: true),
      minLines: 1,
      maxLines: isText ? 4 : 1,
      decoration: InputDecoration(
        labelText: label,
        hintText: input.hasValue ? null : s.text('未设置', 'Unset'),
        suffixIcon: input.required
            ? null
            : IconButton(
                tooltip: s.text('清空${column.name}的值', 'Clear value of ${column.name}'),
                onPressed: _saving || !input.hasValue
                    ? null
                    : () => setState(() {
                        input.controller.clear();
                        input.hasValue = false;
                      }),
                icon: const Icon(Icons.clear),
              ),
      ),
      onChanged: (value) =>
          setState(() => input.hasValue = isText || value.isNotEmpty),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(
          widget.row == null
              ? s.text('添加行', 'Add Row')
              : s.text('编辑单元格', 'Edit Cell'),
        ),
        scrollable: true,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final input in _inputs)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _field(input, s),
                  ),
                _DialogError(
                  _error == null ? null : _tableEditorError(_error!, s),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(s.save),
          ),
        ],
      ),
    );
  }
}

enum _BooleanInput { unset, yes, no }

final class _CellInput {
  _CellInput(this.column, Object? initial, {required this.required})
    : controller = TextEditingController(text: initial?.toString()),
      hasValue = initial != null,
      boolean = switch (initial) {
        true => _BooleanInput.yes,
        false => _BooleanInput.no,
        _ => _BooleanInput.unset,
      };

  final TableColumn column;
  final bool required;
  final TextEditingController controller;
  bool hasValue;
  _BooleanInput boolean;

  Object? get value => column.type == TableColumnType.boolean
      ? switch (boolean) {
          _BooleanInput.unset => null,
          _BooleanInput.yes => true,
          _BooleanInput.no => false,
        }
      : hasValue
      ? const TableExchangeCodec().parseCell(column, controller.text)
      : null;
}

class _DialogError extends StatelessWidget {
  const _DialogError(this.message);

  final String? message;

  @override
  Widget build(BuildContext context) => message == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 8),
          child: NyxStatusBanner(compact: true, message: message!),
        );
}
