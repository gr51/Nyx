// 展示导入选项说明与限制提示，不提前生成文件解析配置。
import 'package:material_ui/material_ui.dart';

/// Options region: informational until a real file is selected and parsed.
class SmartImportOptions extends StatelessWidget {
  const SmartImportOptions({
    super.key,
    required this.note,
    required this.disclaimer,
  });

  final String note;
  final String disclaimer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            '导入选项',
            style: theme.textTheme.titleSmall?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          note,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.6,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          disclaimer,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.6,
          ),
        ),
      ],
    );
  }
}
