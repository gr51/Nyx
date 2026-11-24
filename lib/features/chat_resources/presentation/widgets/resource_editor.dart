// 用同一套草稿表单编辑四类共享资源，并复用安全匹配器预览正则结果。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/safe_chat_pattern.dart';
import 'resource_form.dart';
import 'worldbook_entry_editor.dart';

class ResourceEditor extends StatefulWidget {
  const ResourceEditor({
    super.key,
    required this.kind,
    required this.onSave,
    this.resource,
  });
  final ResourceKind kind;
  final CatalogResource? resource;

  /// Null acknowledges the save; otherwise the returned safe message keeps the
  /// entire draft open. This widget never imports a data-layer implementation.
  final Future<String?> Function(CatalogResource) onSave;
  @override
  State<ResourceEditor> createState() => _ResourceEditorState();
}

class _ResourceEditorState extends State<ResourceEditor> {
  final _form = GlobalKey<FormState>();
  late final _id = widget.resource?.id ?? newOpaqueId();
  late final _revision = widget.resource?.revision ?? 0;
  late final _name = TextEditingController(text: widget.resource?.name);
  late final _body = TextEditingController(
    text: switch (widget.resource) {
      Preset(:final systemPrompt) => systemPrompt,
      QuickPhrase(:final text) => text,
      _ => null,
    },
  );
  late final _action = TextEditingController(
    text: switch (widget.resource) {
      QuickPhrase(:final actionName) => actionName,
      _ => null,
    },
  );
  late final _pattern = TextEditingController(
    text: switch (widget.resource) {
      RegexRule(:final pattern) => pattern,
      _ => null,
    },
  );
  late final _replacement = TextEditingController(
    text: switch (widget.resource) {
      RegexRule(:final replacement) => replacement,
      _ => null,
    },
  );
  late final _order = TextEditingController(
    text: switch (widget.resource) {
      RegexRule(:final order) => '$order',
      _ => '0',
    },
  );
  final _sample = TextEditingController();
  late final List<WorldbookEntry> _entries = switch (widget.resource) {
    Worldbook(:final entries) => List.of(entries),
    _ => [],
  };
  late bool _enabled = switch (widget.resource) {
    RegexRule(:final enabled) => enabled,
    _ => true,
  };
  bool _saving = false;
  String? _error;
  String? _preview;
  String? _previewError;

  @override
  void initState() {
    super.initState();
    for (final controller in [_pattern, _replacement, _sample]) {
      controller.addListener(_clearPreview);
    }
  }

  void _clearPreview() {
    if (_preview != null || _previewError != null) {
      setState(() {
        _preview = null;
        _previewError = null;
      });
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _body,
      _action,
      _pattern,
      _replacement,
      _order,
      _sample,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  CatalogResource _draft() => switch (widget.kind) {
    ResourceKind.preset => Preset(
      id: _id,
      name: _name.text.trim(),
      systemPrompt: _body.text,
      revision: _revision,
    ),
    ResourceKind.worldbook => Worldbook(
      id: _id,
      name: _name.text.trim(),
      entries: _entries,
      revision: _revision,
    ),
    ResourceKind.regex => RegexRule(
      id: _id,
      name: _name.text.trim(),
      pattern: _pattern.text,
      replacement: _replacement.text,
      enabled: _enabled,
      order: int.parse(_order.text),
      revision: _revision,
    ),
    ResourceKind.quickPhrase => QuickPhrase(
      id: _id,
      name: _name.text.trim(),
      actionName: _action.text.trim(),
      text: _body.text,
      revision: _revision,
    ),
  };

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    String? error;
    try {
      error = await widget.onSave(_draft());
    } catch (_) {
      error = '无法保存资源，草稿已保留。';
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = error;
    });
    if (error == null) Navigator.pop(context);
  }

  Future<void> _editEntry([int? index]) async {
    final value = await showDialog<WorldbookEntry>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          WorldbookEntryEditor(entry: index == null ? null : _entries[index]),
    );
    if (!mounted || value == null) return;
    setState(() {
      if (index == null) {
        _entries.add(value);
      } else {
        _entries[index] = value;
      }
    });
  }

  Future<void> _entryAction(int index, String action) async {
    if (action == 'delete') {
      if (!await confirmDelete(context, '词条 ${index + 1}')) return;
      if (mounted) setState(() => _entries.removeAt(index));
    } else {
      final next = index + (action == 'up' ? -1 : 1);
      if (next < 0 || next >= _entries.length) return;
      setState(() {
        final value = _entries.removeAt(index);
        _entries.insert(next, value);
      });
    }
  }

  List<Widget> _worldbookFields() => [
    Text(
      '词条（${_entries.length}/${ResourceCatalogLimits.entries}）',
      style: Theme.of(context).textTheme.titleMedium,
    ),
    for (var index = 0; index < _entries.length; index++)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          _entries[index].enabled
              ? Icons.article_outlined
              : Icons.block_outlined,
          semanticLabel: _entries[index].enabled ? '启用' : '停用',
        ),
        title: Text(
          _entries[index].constant
              ? '常驻词条 ${index + 1}'
              : _entries[index].keys.join('、'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          _entries[index].content,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: () => _editEntry(index),
        trailing: PopupMenuButton<String>(
          tooltip: '词条操作',
          onSelected: (action) => _entryAction(index, action),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'up',
              enabled: index > 0,
              child: const Text('上移'),
            ),
            PopupMenuItem(
              value: 'down',
              enabled: index + 1 < _entries.length,
              child: const Text('下移'),
            ),
            const PopupMenuItem(value: 'delete', child: Text('删除')),
          ],
        ),
      ),
    OutlinedButton.icon(
      onPressed: _entries.length >= ResourceCatalogLimits.entries
          ? null
          : () => _editEntry(),
      icon: const Icon(Icons.add),
      label: const Text('添加词条'),
    ),
  ];

  void _showPreview() {
    try {
      final result = SafeChatPattern.compile(_pattern.text)
          .replace(_sample.text, _replacement.text);
      setState(() {
        _preview = result;
        _previewError = null;
      });
    } on FormatException {
      setState(() {
        _preview = null;
        _previewError = '匹配式无效，或替换结果超过 4096 个字符。';
      });
    }
  }

  List<Widget> _regexFields() => [
    ResourceTextField(
      controller: _pattern,
      label: '匹配式',
      max: ResourceCatalogLimits.pattern,
      helper: r'支持字面量、点、字符类、\d/\s、{1}–{8}；不支持分组和可变重复。',
      validator: (value) {
        if (value == null || value.isEmpty) return '请填写匹配式';
        if (value.contains('\u0000')) return '匹配式包含无效字符';
        try {
          SafeChatPattern.compile(value);
          return null;
        } on FormatException {
          return '匹配式不受支持，最多 64 个字符';
        }
      },
    ),
    ResourceTextField(
      controller: _replacement,
      label: '替换文本',
      max: ResourceCatalogLimits.replacement,
      lines: 2,
      allowEmpty: true,
      helper: '按原样替换；留空表示删除匹配文字。',
    ),
    ResourceTextField(
      controller: _order,
      label: '目录排序',
      max: 4,
      keyboardType: TextInputType.number,
      helper: '用于工坊列表；执行顺序由当前会话选择。',
      validator: (value) {
        final order = int.tryParse(value ?? '');
        return order == null || order < 0 || order > ResourceCatalogLimits.order
            ? '请输入 0–9999'
            : null;
      },
    ),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('启用规则'),
      value: _enabled,
      onChanged: (v) => setState(() => _enabled = v),
    ),
    const SizedBox(height: 12),
    ResourceTextField(
      controller: _sample,
      label: '示例文本',
      max: ResourceCatalogLimits.sample,
      lines: 2,
      allowEmpty: true,
    ),
    Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton(onPressed: _showPreview, child: const Text('查看效果')),
    ),
    if (_previewError != null)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(
          liveRegion: true,
          child: Text(
            _previewError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ),
    if (_preview != null)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('替换结果', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            SelectableText(_preview!.isEmpty ? '（空文本）' : _preview!),
          ],
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) => ResourceFormDialog(
    title:
        '${widget.resource == null ? '新建' : '编辑'}${resourceKindTitle(widget.kind)}',
    formKey: _form,
    onSave: _save,
    busy: _saving,
    error: _error,
    fields: [
      ResourceTextField(
        controller: _name,
        label: '名称',
        max: ResourceCatalogLimits.name,
        labelOnly: true,
      ),
      ...switch (widget.kind) {
        ResourceKind.preset => [
          ResourceTextField(
            controller: _body,
            label: '系统指令',
            max: ResourceCatalogLimits.systemPrompt,
            lines: 6,
          ),
        ],
        ResourceKind.worldbook => _worldbookFields(),
        ResourceKind.regex => _regexFields(),
        ResourceKind.quickPhrase => [
          ResourceTextField(
            controller: _action,
            label: '动作名称',
            max: ResourceCatalogLimits.name,
            labelOnly: true,
          ),
          ResourceTextField(
            controller: _body,
            label: '插入文字',
            max: ResourceCatalogLimits.phrase,
            lines: 5,
          ),
        ],
      },
    ],
  );
}
