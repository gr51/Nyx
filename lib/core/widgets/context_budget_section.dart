// 复用上下文窗口输入供工坊保存预算，并保留旧记忆页的本地预览控件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/context_token_field.dart';

/// Slider bounds mirror the prototype's 2,048–32,768 token range.
class ContextBudgetSection extends StatelessWidget {
  const ContextBudgetSection({
    super.key,
    required this.tokens,
    required this.onChanged,
  }) : controller = null, maxTokens = 32768, enabled = true;

  const ContextBudgetSection.input({
    super.key,
    required TextEditingController this.controller,
    required this.maxTokens,
    this.enabled = true,
  }) : tokens = 0, onChanged = null;

  final int tokens;
  final ValueChanged<int>? onChanged;
  final TextEditingController? controller;
  final int maxTokens;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    if (controller case final input?) {
      return ContextTokenField(
        controller: input,
        maxTokens: maxTokens,
        emptyHint: s.text('留空不限制', 'Leave empty for no limit'),
        enabled: enabled,
      );
    }
    final value = tokens.toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (match) => ',',
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Row(
                children: [
                  Expanded(
                    child: Text(s.text('短期上下文窗口', 'Short-term context window')),
                  ),
                  Text(
                    '$value tok',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Slider(
              value: tokens.toDouble(),
              min: 2048,
              max: 32768,
              divisions: 30,
              label: '$value tok',
              onChanged: onChanged == null ? null : (value) => onChanged!(value.round()),
            ),
            Text(
              s.text(
                '仅预览预算数值，不读取对话或改变实际上下文。',
                'Preview budget only; does not read chats or alter actual context.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
