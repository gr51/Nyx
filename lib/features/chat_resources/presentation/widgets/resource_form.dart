// 资源编辑共用的称呼、名称校验、弹窗与文字字段，保持工坊表单一致。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';

String resourceKindTitle(ResourceKind kind, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (kind) {
    ResourceKind.preset => tr('预设', 'Presets'),
    ResourceKind.worldbook => tr('世界书', 'Worldbooks'),
    ResourceKind.regex => tr('正则', 'Regex'),
    ResourceKind.quickPhrase => tr('快捷短语', 'Quick Phrases'),
  };
}

String resourceImportIssueMessage(
  ResourceKind kind,
  ResourceImportIssue issue, [
  NyxStrings? s,
]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  final title = resourceKindTitle(kind, s);
  return switch (issue) {
    ResourceImportIssue.unreadable => tr('无法读取这个文件。', 'Unable to read this file.'),
    ResourceImportIssue.unrecognized => tr(
      '不是可识别的$title文件。',
      'Not a recognized $title file.',
    ),
    ResourceImportIssue.tooLarge => tr(
      '$title内容超出限制。',
      '$title content exceeds the limit.',
    ),
  };
}

/// What is wrong with the name typed for a resource or one of its items, or
/// null. Spaces around it are not kept.
String? checkResourceName(String? value, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  final text = (value ?? '').trim();
  if (text.isEmpty) return tr('请填写名称', 'Please enter a name');
  return ResourceCatalogLimits.validLabel(text, ResourceCatalogLimits.name)
      ? null
      : tr('名称包含无效字符', 'Name contains invalid characters');
}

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
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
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
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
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
                  child: NyxStatusBanner(compact: true, message: error!),
                ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: busy ? null : () => Navigator.pop(context),
                    child: Text(NyxStrings.of(context).cancel),
                  ),
                  FilledButton(
                    onPressed: busy ? null : onSave,
                    child: Text(NyxStrings.of(context).save),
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
    this.labelOnly = false,
    this.focusNode,
  });
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String label;
  final int max;
  final int lines;

  /// A name rather than free text: one line without control characters.
  final bool labelOnly;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final min = lines > 2 ? 2 : lines;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NyxFieldLabel(label),
          TextFormField(
            controller: controller,
            focusNode: focusNode,
            minLines: min,
            maxLines: lines == 1 ? 1 : min + 4,
            maxLength: max,
            keyboardType:
                lines > 1 ? TextInputType.multiline : TextInputType.text,
            decoration: InputDecoration(
              hintText: s.text('填写$label', 'Enter $label'),
              counterText: '',
              errorMaxLines: 2,
            ),
            validator: (value) {
              final text = value ?? '';
              if (text.trim().isEmpty) {
                return s.text('请填写$label', 'Please enter $label');
              }
              if (text.length > max) {
                return s.text('最多 $max 个字符', 'Up to $max characters');
              }
              if (text.contains('\u0000') ||
                  (labelOnly && !ResourceCatalogLimits.validLabel(text, max))) {
                return s.text('$label包含无效字符', '$label contains invalid characters');
              }
              return null;
            },
          ),
        ],
      ),
    );
  }
}
