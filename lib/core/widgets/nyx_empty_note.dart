// 列表区块内的统一空状态文案：一行“还没有…/没有匹配的…”标题，可附一句下一步提示。
import 'package:material_ui/material_ui.dart';

class NyxEmptyNote extends StatelessWidget {
  const NyxEmptyNote(
    this.title, {
    super.key,
    this.hint,
    this.padding = const EdgeInsets.fromLTRB(20, 8, 20, 0),
  });

  final String title;
  final String? hint;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          Text(title, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
          if (hint case final value?)
            Text(
              value,
              style: theme.textTheme.bodySmall?.copyWith(
                color: muted.withValues(alpha: 0.8),
              ),
            ),
        ],
      ),
    );
  }
}
