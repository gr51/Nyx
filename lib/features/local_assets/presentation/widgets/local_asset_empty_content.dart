// 展示本地资源列表的真实空状态，不填充示例资源数据。
import 'package:material_ui/material_ui.dart';

/// Styled like a prototype asset row, but intentionally holds no sample data.
class LocalAssetEmptyContent extends StatelessWidget {
  const LocalAssetEmptyContent({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(
                  Icons.folder_off_outlined,
                  size: 32,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              Semantics(
                header: true,
                child: Text(
                  '列表为空',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onSurface,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '当前没有可显示的本地资源。文件列表与行布局已预留，但不展示示例文件。',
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
