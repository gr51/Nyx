// 为调用方提供的真实角色状态内容提供一致容器，不虚构状态数值。
import 'package:material_ui/material_ui.dart';

/// Container for an actual RPG/status presentation supplied by the caller.
/// This widget provides no fabricated character state or status values.
class ChatRpgPanel extends StatelessWidget {
  const ChatRpgPanel({super.key, required this.child, this.title = '状态面板'});

  final Widget child;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.labelMedium),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}
