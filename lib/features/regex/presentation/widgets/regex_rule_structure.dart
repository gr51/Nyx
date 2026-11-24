// 展示未接入的正则规则字段结构，不代表已加载或可执行的规则。
import 'package:material_ui/material_ui.dart';

/// A single schema-shaped placeholder. It is deliberately inert and does not
/// represent a loaded rule, a match, or executable regex text.
class RegexRuleStructure extends StatelessWidget {
  const RegexRuleStructure({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('规则结构', style: theme.textTheme.titleSmall),
                ),
                ExcludeSemantics(
                  child: Icon(
                    Icons.rule_folder_outlined,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              '规则名称 · /匹配表达式/',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 7),
            const Divider(height: 1),
            const SizedBox(height: 7),
            Text(
              '时机：接收时 / 仅显示 / 显示与发送',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              '暂无规则。结构仅作占位，不执行任何匹配。',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
