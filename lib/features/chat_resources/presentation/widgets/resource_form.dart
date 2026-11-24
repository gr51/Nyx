// 复用资源编辑的弹窗、字段、限制提示及删除确认，保持工坊表单一致。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';

String resourceKindTitle(ResourceKind kind) => switch (kind) {
  ResourceKind.preset => '预设',
  ResourceKind.worldbook => '世界书',
  ResourceKind.regex => '正则',
  ResourceKind.quickPhrase => '快捷短语',
};

Future<bool> confirmResourceDelete(
  BuildContext context,
  String name, {
  String? message,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除“$name”？'),
        content: Text(message ?? '此操作无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    ) ??
    false;

class ResourceFormDialog extends StatelessWidget {
  const ResourceFormDialog({
    super.key,
    required this.title,
    required this.formKey,
    required this.fields,
    required this.onSave,
    this.busy = false,
    this.error,
  });
  final String title;
  final GlobalKey<FormState> formKey;
  final List<Widget> fields;
  final VoidCallback onSave;
  final bool busy;
  final String? error;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: SizedBox(
        width: 640,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 20),
              Flexible(
                child: SingleChildScrollView(
                  child: ExcludeFocus(
                    excluding: busy,
                    child: AbsorbPointer(
                      absorbing: busy,
                      child: Form(
                        key: formKey,
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: fields,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: busy ? null : () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: busy ? null : onSave,
                    child: const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class ResourceTextField extends StatelessWidget {
  const ResourceTextField({
    super.key,
    required this.controller,
    required this.label,
    required this.max,
    this.lines = 1,
    this.allowEmpty = false,
    this.labelOnly = false,
    this.helper,
    this.validator,
    this.keyboardType,
  });
  final TextEditingController controller;
  final String label;
  final int max;
  final int lines;
  final bool allowEmpty;
  final bool labelOnly;
  final String? helper;
  final String? Function(String?)? validator;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      controller: controller,
      minLines: lines,
      maxLines: lines == 1 ? 1 : lines + 4,
      maxLength: max,
      keyboardType:
          keyboardType ??
          (lines > 1 ? TextInputType.multiline : TextInputType.text),
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 3,
      ),
      validator:
          validator ??
          (value) {
            final text = value ?? '';
            if (!allowEmpty && text.trim().isEmpty) return '请填写$label';
            if (text.length > max) return '最多 $max 个字符';
            if (text.contains('\u0000') ||
                (labelOnly && !ResourceCatalogLimits.validLabel(text, max))) {
              return '$label包含无效字符';
            }
            return null;
          },
    ),
  );
}
