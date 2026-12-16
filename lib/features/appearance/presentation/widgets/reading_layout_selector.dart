// 提供气泡、小说与视觉小说阅读模式的胶囊滑槽分段选择器。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class ReadingLayoutSelector extends StatelessWidget {
  const ReadingLayoutSelector({
    super.key,
    this.compact = false,
    this.onChanged,
    this.galgameDisabledReason,
  });

  final bool compact;
  final ValueChanged<NyxLayoutMode>? onChanged;
  final String? galgameDisabledReason;

  static double horizontalWidth(BuildContext context, {required bool compact}) {
    final textSize = MediaQuery.textScalerOf(context).scale(12);
    return 3 * ((compact ? 4 : 6) * textSize + 18);
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final nyx = context.nyx;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final duration = NyxMotion.duration(context, NyxMotion.short);
    final disabledReason = galgameDisabledReason?.trim();
    final hasDisabledReason = disabledReason != null && disabledReason.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final vertical =
                constraints.maxWidth < horizontalWidth(context, compact: compact);
            final items = [
              for (final mode in NyxLayoutMode.values)
                _LayoutOption(
                  label: switch (mode) {
                    NyxLayoutMode.bubble => compact
                        ? s.text('气泡', 'Bubble')
                        : s.text('气泡模式', 'Bubble Mode'),
                    NyxLayoutMode.novel => compact
                        ? s.text('小说', 'Novel')
                        : s.text('小说模式', 'Novel Mode'),
                    NyxLayoutMode.galgame => compact
                        ? s.text('视觉小说', 'VN')
                        : s.text('视觉小说模式', 'Visual Novel'),
                  },
                  compact: compact,
                  selected:
                      nyx.layoutMode == mode &&
                      !(mode == NyxLayoutMode.galgame && hasDisabledReason),
                  disabled: mode == NyxLayoutMode.galgame && hasDisabledReason,
                  disabledReason: mode == NyxLayoutMode.galgame
                      ? disabledReason
                      : null,
                  duration: duration,
                  onTap:
                      onChanged == null ||
                          (mode == NyxLayoutMode.galgame && hasDisabledReason)
                      ? null
                      : () => onChanged!(mode),
                ),
            ];
            return DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: nyx.border.withValues(alpha: 0.85),
                  width: 0.8,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: vertical
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 3,
                        children: items,
                      )
                    : Row(
                        spacing: 3,
                        children: [
                          for (final item in items) Expanded(child: item),
                        ],
                      ),
              ),
            );
          },
        ),
        if (hasDisabledReason)
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 2, right: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 5,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 14,
                    color: nyx.muted,
                  ),
                ),
                Expanded(
                  child: Text(
                    disabledReason,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: nyx.muted,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _LayoutOption extends StatelessWidget {
  const _LayoutOption({
    required this.label,
    required this.compact,
    required this.selected,
    required this.disabled,
    required this.disabledReason,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final bool compact;
  final bool selected;
  final bool disabled;
  final String? disabledReason;
  final Duration duration;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final theme = Theme.of(context);
    final option = Semantics(
      button: true,
      enabled: !disabled && onTap != null,
      selected: selected,
      hint: disabledReason,
      child: AnimatedContainer(
        duration: duration,
        curve: NyxMotion.curve,
        decoration: BoxDecoration(
          color: selected ? nyx.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: selected
              ? Border.all(
                  color: nyx.border.withValues(alpha: 0.9),
                  width: 0.8,
                )
              : null,
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: nyx.brightness == Brightness.dark ? 0.25 : 0.06,
                    ),
                    blurRadius: 6,
                    offset: const Offset(0, 1),
                  ),
                ]
              : const [],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: disabled ? null : onTap,
            mouseCursor: disabled ? SystemMouseCursors.forbidden : null,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: compact ? 40 : 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontSize: 12,
                      color: disabled
                          ? nyx.muted.withValues(alpha: 0.42)
                          : selected
                          ? nyx.text
                          : nyx.muted,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (disabled && disabledReason != null) {
      return Tooltip(message: disabledReason!, child: option);
    }
    return option;
  }
}
