// 编辑一条世界书词条，在保存书之前保留稳定身份、关键词和启用状态。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import 'resource_form.dart';

class WorldbookEntryEditor extends StatefulWidget {
  const WorldbookEntryEditor({super.key, this.entry});
  final WorldbookEntry? entry;
  @override
  State<WorldbookEntryEditor> createState() => _WorldbookEntryEditorState();
}

class _WorldbookEntryEditorState extends State<WorldbookEntryEditor> {
  final _form = GlobalKey<FormState>();
  late final String _id = widget.entry?.id ?? newOpaqueId();
  late final _keys = TextEditingController(text: widget.entry?.keys.join('\n'));
  late final _content = TextEditingController(text: widget.entry?.content);
  late bool _constant = widget.entry?.constant ?? false;
  late bool _enabled = widget.entry?.enabled ?? true;

  List<String> get _parsedKeys => _keys.text
      .split('\n')
      .map((v) => v.trim())
      .where((v) => v.isNotEmpty)
      .toList();

  @override
  void dispose() {
    _keys.dispose();
    _content.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(
      context,
      WorldbookEntry(
        id: _id,
        keys: _parsedKeys,
        content: _content.text,
        constant: _constant,
        enabled: _enabled,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ResourceFormDialog(
    title: widget.entry == null ? '添加词条' : '编辑词条',
    formKey: _form,
    onSave: _save,
    fields: [
      ResourceTextField(
        controller: _keys,
        label: '关键词',
        max: ResourceCatalogLimits.keys * (ResourceCatalogLimits.keyLength + 1),
        lines: 2,
        helper: '每行一个，最多 16 个；常驻词条可留空。',
        validator: (_) {
          final keys = _parsedKeys;
          if (!_constant && keys.isEmpty) return '请填写关键词，或设为常驻';
          if (keys.length > ResourceCatalogLimits.keys) return '最多 16 个关键词';
          if (keys.toSet().length != keys.length) return '关键词不能重复';
          if (keys.any(
            (k) => !ResourceCatalogLimits.validLabel(
              k,
              ResourceCatalogLimits.keyLength,
            ),
          )) {
            return '每个关键词最多 64 个字符，不能包含控制字符';
          }
          return null;
        },
      ),
      ResourceTextField(
        controller: _content,
        label: '正文',
        max: ResourceCatalogLimits.content,
        lines: 5,
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('常驻'),
        value: _constant,
        onChanged: (v) => setState(() => _constant = v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('启用'),
        value: _enabled,
        onChanged: (v) => setState(() => _enabled = v),
      ),
    ],
  );
}
