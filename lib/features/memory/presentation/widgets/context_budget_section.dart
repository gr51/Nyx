// 展示短期上下文令牌预算，并提供限定范围的调整滑块。
import 'package:material_ui/material_ui.dart';

/// Slider bounds mirror the prototype's 2,048–32,768 token range.
class ContextBudgetSection extends StatelessWidget {
  const ContextBudgetSection({
    super.key,
    required this.tokens,
    required this.onChanged,
  });

  final int tokens;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                  const Expanded(child: Text('短期上下文窗口')),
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
              onChanged: (value) => onChanged(value.round()),
            ),
            Text(
              '仅预览预算数值，不读取对话或改变实际上下文。',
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
