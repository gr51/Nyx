// 统一的内联状态与错误提示卡片，提供柔和底色、细边框、状态图标与可选操作区。
import 'package:material_ui/material_ui.dart';

enum NyxStatusTone { error, info, success }

class NyxStatusBanner extends StatelessWidget {
  const NyxStatusBanner({
    super.key,
    required this.message,
    this.tone = NyxStatusTone.error,
    this.icon,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(12, 10, 12, 10),
    this.borderRadius = 14,
    this.liveRegion = true,
    this.compact = false,
  });

  final String message;
  final NyxStatusTone tone;
  final IconData? icon;
  final List<Widget> actions;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final bool liveRegion;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final (Color bg, Color border, Color accent, IconData defaultIcon) =
        switch (tone) {
          NyxStatusTone.error => (
            colors.errorContainer.withValues(alpha: isDark ? 0.22 : 0.38),
            colors.error.withValues(alpha: 0.28),
            colors.error,
            Icons.error_outline_rounded,
          ),
          NyxStatusTone.success => (
            colors.primaryContainer.withValues(alpha: isDark ? 0.22 : 0.36),
            colors.primary.withValues(alpha: 0.26),
            colors.primary,
            Icons.check_circle_outline_rounded,
          ),
          NyxStatusTone.info => (
            colors.surfaceContainerHighest.withValues(
              alpha: isDark ? 0.45 : 0.65,
            ),
            colors.outlineVariant.withValues(alpha: 0.32),
            colors.onSurfaceVariant,
            Icons.info_outline_rounded,
          ),
        };

    final textWidget = Text(
      message,
      style: theme.textTheme.bodySmall?.copyWith(
        color: colors.onSurface,
        height: 1.4,
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: border, width: 0.75),
      ),
      child: Padding(
        padding: compact
            ? const EdgeInsets.fromLTRB(10, 8, 10, 8)
            : padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    icon ?? defaultIcon,
                    size: compact ? 15 : 16,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: liveRegion
                      ? Semantics(liveRegion: true, child: textWidget)
                      : textWidget,
                ),
              ],
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 4, children: actions),
            ],
          ],
        ),
      ),
    );
  }
}

ButtonStyle nyxBannerActionStyle(BuildContext context) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;
  return TextButton.styleFrom(
    backgroundColor: theme.colorScheme.secondaryContainer.withValues(
      alpha: isDark ? 0.55 : 0.75,
    ),
    foregroundColor: theme.colorScheme.onSecondaryContainer,
    minimumSize: const Size(0, 32),
    padding: const EdgeInsets.symmetric(horizontal: 12),
    visualDensity: VisualDensity.compact,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    textStyle: theme.textTheme.labelMedium,
  );
}
