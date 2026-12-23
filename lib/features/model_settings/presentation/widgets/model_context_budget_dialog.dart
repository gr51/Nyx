// 编辑默认上下文窗口草稿并通过现有模型配置控制器提交，失败时保留输入。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/context_budget_section.dart';

import '../../domain/models/model_configuration.dart';
import '../view_models/model_settings_view_model.dart';

class ModelContextBudgetDialog extends StatefulWidget {
  const ModelContextBudgetDialog({super.key, required this.model});

  final ModelSettingsViewModel model;

  @override
  State<ModelContextBudgetDialog> createState() =>
      _ModelContextBudgetDialogState();
}

class _ModelContextBudgetDialogState extends State<ModelContextBudgetDialog> {
  final _form = GlobalKey<FormState>();
  late final _expected = widget.model.configuration;
  late final _controller = TextEditingController(
    text: '${_expected.contextTokens ?? ''}',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final result = await widget.model.setContextTokens(
      int.tryParse(_controller.text.trim()),
      expected: _expected,
    );
    if (result != null && mounted) Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.model,
    builder: (context, _) {
      final s = NyxStrings.of(context);
      return PopScope(
        canPop: !widget.model.saving,
        child: AlertDialog(
          title: Text(s.text('默认上下文窗口', 'Default Context Window')),
          scrollable: true,
          content: Form(
            key: _form,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ContextBudgetSection.input(
                    controller: _controller,
                    maxTokens: ModelConfiguration.maxContextTokens,
                    enabled: !widget.model.busy,
                  ),
                  if (widget.model.error case final message?) ...[
                    const SizedBox(height: 12),
                    Text(
                      message,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: widget.model.busy
                  ? null
                  : () => Navigator.of(context).pop(),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: widget.model.busy ? null : _save,
              child: Text(s.save),
            ),
          ],
        ),
      );
    },
  );
}
