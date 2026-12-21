// 统一的内联状态与错误提示卡片，提供干净的卡片底色、细边框、语义图标徽章与紧凑操作区。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';

enum NyxStatusTone { error, info, success }

class NyxStatusBanner extends StatelessWidget {
  const NyxStatusBanner({
    super.key,
    required this.message,
    this.tone = NyxStatusTone.error,
    this.icon,
    this.actions = const [],
    this.onDismiss,
    this.dismissTooltip,
    this.padding = const EdgeInsets.fromLTRB(12, 10, 12, 10),
    this.borderRadius = 14,
    this.liveRegion = true,
    this.compact = false,
  });

  final String message;
  final NyxStatusTone tone;
  final IconData? icon;
  final List<Widget> actions;
  final VoidCallback? onDismiss;
  final String? dismissTooltip;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final bool liveRegion;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = NyxSurfaceTokens.of(theme);
    final isDark = nyx.brightness == Brightness.dark;

    final (Color accent, IconData defaultIcon) = switch (tone) {
      NyxStatusTone.error => (colors.error, Icons.error_outline_rounded),
      NyxStatusTone.success => (nyx.accent, Icons.check_circle_outline_rounded),
      NyxStatusTone.info => (nyx.muted, Icons.info_outline_rounded),
    };

    final borderColor = switch (tone) {
      NyxStatusTone.error => colors.error.withValues(alpha: isDark ? 0.32 : 0.24),
      NyxStatusTone.success => nyx.accent.withValues(alpha: isDark ? 0.28 : 0.20),
      NyxStatusTone.info => nyx.border.withValues(alpha: isDark ? 0.8 : 0.9),
    };

    final textWidget = Text(
      message,
      style: theme.textTheme.bodySmall?.copyWith(
        color: nyx.text,
        height: 1.45,
      ),
    );

    final badgeSize = compact ? 20.0 : 24.0;
    final iconBadge = Container(
      width: badgeSize,
      height: badgeSize,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(compact ? 6 : 8),
      ),
      alignment: Alignment.center,
      child: Icon(
        icon ?? defaultIcon,
        size: compact ? 13.5 : 15,
        color: accent,
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: borderColor, width: 0.8),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: nyx.text.withValues(alpha: 0.04),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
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
                iconBadge,
                const SizedBox(width: 9),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(top: compact ? 1 : 2),
                    child: liveRegion
                        ? Semantics(liveRegion: true, child: textWidget)
                        : textWidget,
                  ),
                ),
                if (onDismiss != null) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: dismissTooltip ??
                        NyxStrings.tr(context, '关闭提示', 'Dismiss'),
                    onPressed: onDismiss,
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 40,
                    ),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    style: IconButton.styleFrom(
                      foregroundColor: nyx.muted,
                      tapTargetSize: MaterialTapTargetSize.padded,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ],
            ),
            if (actions.isNotEmpty) ...[
              SizedBox(height: compact ? 6 : 8),
              Padding(
                padding: EdgeInsetsDirectional.only(start: badgeSize + 9),
                child: Wrap(spacing: 8, runSpacing: 6, children: actions),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

ButtonStyle nyxBannerActionStyle(BuildContext context) {
  final theme = Theme.of(context);
  final nyx = NyxSurfaceTokens.of(theme);
  final isDark = nyx.brightness == Brightness.dark;
  return TextButton.styleFrom(
    backgroundColor: nyx.surfaceAlt.withValues(alpha: isDark ? 0.72 : 0.8),
    foregroundColor: nyx.text,
    minimumSize: const Size(0, 32),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
    side: BorderSide(
      color: nyx.border.withValues(alpha: isDark ? 0.85 : 0.9),
      width: 0.75,
    ),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    textStyle: theme.textTheme.labelMedium?.copyWith(
      fontWeight: FontWeight.w500,
    ),
  );
}
