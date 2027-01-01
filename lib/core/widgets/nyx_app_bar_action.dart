// 为 46dp 顶栏提供克制、统一尺寸的主操作与次操作按钮，避免 44dp 默认按钮撑满标题栏。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';

/// 顶栏主操作：浅强调底色 + 强调文字，高 32dp，适配保存、应用、导入、安装等高频动作。
class NyxAppBarPrimaryAction extends StatelessWidget {
  const NyxAppBarPrimaryAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.endPadding = 8,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double endPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = NyxSurfaceTokens.of(theme);
    final enabled = onPressed != null;
    final foreground = enabled
        ? tokens.accent
        : tokens.muted.withValues(alpha: 0.48);
    final background = enabled
        ? tokens.accent.withValues(alpha: 0.12)
        : tokens.surfaceAlt.withValues(alpha: 0.65);

    return Padding(
      padding: EdgeInsetsDirectional.only(end: endPadding),
      child: Center(
        child: Material(
          color: background,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: icon == null ? 12 : 10,
                  vertical: 5,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon case final data?) ...[
                      Icon(data, size: 16, color: foreground),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: foreground,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶栏次级文字操作：中性弱化文字，高 32dp，用于恢复默认、沿用全局等辅助动作。
class NyxAppBarTextAction extends StatelessWidget {
  const NyxAppBarTextAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.endPadding = 4,
  });

  final String label;
  final VoidCallback? onPressed;
  final double endPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = NyxSurfaceTokens.of(theme);
    final enabled = onPressed != null;
    final foreground = enabled
        ? tokens.muted
        : tokens.muted.withValues(alpha: 0.42);

    return Padding(
      padding: EdgeInsetsDirectional.only(end: endPadding),
      child: Center(
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                child: Center(
                  child: Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: foreground,
                      height: 1.2,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
