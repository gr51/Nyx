// 展示尚无世界书时的说明，明确文件接入与导入预览的当前边界。
import 'package:material_ui/material_ui.dart';

/// 世界书空态：明确说明文件接入尚未完成，导入只打开上层预览。
class LorebooksEmptyState extends StatelessWidget {
  const LorebooksEmptyState({super.key});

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
                  Icons.auto_stories_outlined,
                  size: 40,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                '还没有世界书',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '世界书用于按关键词或常驻规则组织背景设定。\n'
                '文件选择与解析尚未接入，当前不会创建任何条目。',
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
