// 展示长期记忆功能说明与启用开关，并向页面报告预览状态变更。
import 'package:material_ui/material_ui.dart';

class LongTermMemorySection extends StatelessWidget {
  const LongTermMemorySection({
    super.key,
    required this.enabled,
    required this.onChanged,
  });

  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Semantics(
          header: true,
          child: SwitchListTile(
            value: enabled,
            onChanged: onChanged,
            title: const Text('启用长期记忆 (LTM)'),
            subtitle: const Text('自动摘要关键剧情并向量检索注入'),
            secondary: ExcludeSemantics(
              child: Icon(
                Icons.psychology_outlined,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ),
    );
  }
}
