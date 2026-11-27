// 展示启用长期记忆注入的开关，由页面决定设置的作用域。
import 'package:material_ui/material_ui.dart';

class LongTermMemorySection extends StatelessWidget {
  const LongTermMemorySection({
    super.key,
    required this.enabled,
    required this.onChanged,
  });

  final bool enabled;
  final ValueChanged<bool>? onChanged;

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
