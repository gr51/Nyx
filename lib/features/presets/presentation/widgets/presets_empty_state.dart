// 展示尚无预设时的说明，提示导入不会自动应用预设。
import 'package:material_ui/material_ui.dart';

/// 预设空态：说明选择器与提示词栈尚未有真实数据，导入不会自动应用。
class PresetsEmptyState extends StatelessWidget {
  const PresetsEmptyState({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Semantics(
          header: true,
          liveRegion: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(
                  Icons.tune_outlined,
                  size: 40,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                '还没有预设',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '预设用于整理采样参数与提示词栈。\n'
                '文件解析和选用逻辑尚未接入，当前不会应用任何预设。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
