// 编辑当前会话的世界书扫描与字符预算，复用有界整数输入并支持清除覆盖。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';

import '../../domain/models/chat_worldbook_settings.dart';

class ChatWorldbookSettingsDialog extends StatefulWidget {
  const ChatWorldbookSettingsDialog({
    super.key,
    required this.initial,
    required this.canChange,
    required this.onApply,
  });

  final ChatWorldbookSettings initial;
  final bool canChange;
  final bool Function(ChatWorldbookSettings) onApply;

  @override
  State<ChatWorldbookSettingsDialog> createState() =>
      _ChatWorldbookSettingsDialogState();
}

class _ChatWorldbookSettingsDialogState
    extends State<ChatWorldbookSettingsDialog> {
  final _form = GlobalKey<FormState>();
  late final _depth = TextEditingController(
    text: widget.initial.scanDepth?.toString() ?? '',
  );
  late final _budget = TextEditingController(
    text: widget.initial.characterBudget?.toString() ?? '',
  );

  @override
  void dispose() {
    _depth.dispose();
    _budget.dispose();
    super.dispose();
  }

  void _apply(ChatWorldbookSettings value) {
    if (widget.canChange && widget.onApply(value)) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return AlertDialog(
      title: Text(s.text('会话世界书设置', 'Session worldbook settings')),
      scrollable: true,
      actionsOverflowButtonSpacing: 8,
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: AbsorbPointer(
            absorbing: !widget.canChange,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PromptNumberField(
                  key: const Key('worldbook-settings-depth'),
                  controller: _depth,
                  max: ChatWorldbookSettings.maxScanDepth,
                  optional: true,
                  label: s.text('扫描最近消息数', 'Scan depth (recent messages)'),
                  helper: s.text(
                    '留空继承书级设置，未设置时扫描 2 条；词条深度优先',
                    'Blank inherits book setting (default 2); entry depth takes precedence',
                  ),
                ),
                const SizedBox(height: 16),
                PromptNumberField(
                  key: const Key('worldbook-settings-budget'),
                  controller: _budget,
                  max: ChatWorldbookSettings.maxCharacterBudget,
                  optional: true,
                  label: s.text('字符预算', 'Character budget'),
                  helper: s.text(
                    '留空默认 32768（UTF-16）；忽略预算词条可超出',
                    'Blank defaults to 32768 (UTF-16); budget-ignoring entries may exceed',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: widget.canChange
              ? () => _apply(const ChatWorldbookSettings.defaults())
              : null,
          child: Text(s.text('恢复默认', 'Reset defaults')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.cancel),
        ),
        FilledButton(
          onPressed: widget.canChange
              ? () {
                  if (!_form.currentState!.validate()) return;
                  _apply(
                    ChatWorldbookSettings(
                      scanDepth: int.tryParse(_depth.text),
                      characterBudget: int.tryParse(_budget.text),
                      includeNames: widget.initial.includeNames,
                    ),
                  );
                }
              : null,
          child: Text(s.text('应用', 'Apply')),
        ),
      ],
    );
  }
}
