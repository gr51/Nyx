// 展示导入弹层标题、支持格式摘要与关闭按钮。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

/// Presentational header for the smart-import sheet.
class SmartImportHeader extends StatelessWidget {
  const SmartImportHeader({
    super.key,
    required this.title,
    required this.formats,
    required this.onClose,
  });

  final String title;
  final String formats;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final s = NyxStrings.of(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                formats,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        IconButton(
          tooltip: s.text('关闭导入预览', 'Close import preview'),
          onPressed: onClose,
          style: IconButton.styleFrom(
            minimumSize: const Size(48, 48),
            foregroundColor: colors.onSurfaceVariant,
          ),
          icon: const Icon(Icons.close_rounded, size: 22),
        ),
      ],
    );
  }
}
