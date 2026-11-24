// 展示正则页面中关于状态面板与原始标签渲染切换的说明。
import 'package:material_ui/material_ui.dart';

/// Explains the prototype's rendering note without claiming a rule exists.
class RegexRulesGuide extends StatelessWidget {
  const RegexRulesGuide({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          '关闭「RPG 状态面板渲染」后，返回聊天室可实时看到消息退回原始 '
          '<status> 标签。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
