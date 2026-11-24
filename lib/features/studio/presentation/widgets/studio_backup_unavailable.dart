// 展示备份功能尚未实现的说明，不执行导出或保存操作。
import 'package:material_ui/material_ui.dart';

/// Deliberately inert: backup is not implemented in this UI skeleton.
class StudioBackupUnavailable extends StatelessWidget {
  const StudioBackupUnavailable({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
          child: Text('系统与备份', style: theme.textTheme.titleSmall),
        ),
        Semantics(
          container: true,
          child: Card(
            color: colors.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('导出单机备份', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    '包含对话、角色、主题、正则与插件配置',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '暂不可用：当前界面不导出、不保存备份。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
