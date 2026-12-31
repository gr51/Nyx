// 用统一的文字、图标和主题色呈现插件的安装、启用与错误状态。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

class PluginStatusBadge extends StatelessWidget {
  const PluginStatusBadge({
    super.key,
    required this.label,
    required this.icon,
    this.active = false,
    this.error = false,
  });

  final String label;
  final IconData icon;
  final bool active;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = error
        ? colors.onErrorContainer
        : active
        ? colors.onSecondaryContainer
        : context.nyx.muted;
    final background = error
        ? colors.errorContainer
        : active
        ? colors.secondaryContainer
        : colors.surfaceContainerHigh;

    return Semantics(
      label: label,
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: foreground),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
