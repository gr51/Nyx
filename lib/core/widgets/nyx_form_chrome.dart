// 统一提供无缺口表单外部标签、聚焦光晕搜索栏、语义提示横幅与空态卡片，避免各功能页重复样式。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

/// Crisp external label above a soft-filled field, eliminating floating-label notches.
class NyxFieldLabel extends StatelessWidget {
  const NyxFieldLabel(this.label, {super.key, this.required = false});

  final String label;
  final bool required;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.labelMedium?.copyWith(
      color: NyxSurfaceTokens.of(theme).muted,
      fontWeight: FontWeight.w600,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: Text.rich(
        TextSpan(
          text: label,
          style: style,
          children: [
            if (required)
              TextSpan(
                text: ' *',
                style: style?.copyWith(color: colors.error),
              ),
          ],
        ),
      ),
    );
  }
}

/// Recessed focus-reactive search capsule with subtle elevation glow and live clear affordance.
class NyxSearchCapsule extends StatefulWidget {
  const NyxSearchCapsule({
    super.key,
    this.fieldKey,
    this.controller,
    this.focusNode,
    required this.hintText,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.hasQuery,
    this.enabled = true,
    this.compact = false,
    this.clearTooltip,
  });

  final Key? fieldKey;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;
  final VoidCallback? onClear;
  final bool? hasQuery;
  final bool enabled;
  final bool compact;
  final String? clearTooltip;

  @override
  State<NyxSearchCapsule> createState() => _NyxSearchCapsuleState();
}

class _NyxSearchCapsuleState extends State<NyxSearchCapsule> {
  bool _focused = false;

  void _handleClear() {
    if (widget.onClear != null) {
      widget.onClear!();
    } else {
      widget.controller?.clear();
      widget.onChanged?.call('');
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = NyxSurfaceTokens.of(theme);
    final colors = theme.colorScheme;
    final isDark = nyx.brightness == Brightness.dark;
    final compact = widget.compact;
    final hasText =
        widget.hasQuery ?? (widget.controller?.text.isNotEmpty ?? false);

    return Focus(
      onFocusChange: (focused) {
        if (_focused != focused) setState(() => _focused = focused);
      },
      child: AnimatedContainer(
        duration: NyxMotion.duration(context),
        curve: NyxMotion.curve,
        decoration: BoxDecoration(
          color: _focused ? colors.surface : colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(compact ? 11 : 14),
          border: Border.all(
            color: _focused ? nyx.accent : colors.outline.withValues(alpha: 0.7),
            width: _focused ? 1.2 : 0.8,
          ),
          boxShadow: _focused
              ? [
                  BoxShadow(
                    color: nyx.accent.withValues(alpha: isDark ? 0.14 : 0.06),
                    blurRadius: 8,
                    offset: const Offset(0, 1),
                  ),
                ]
              : const [],
        ),
        child: TextField(
          key: widget.fieldKey,
          controller: widget.controller,
          focusNode: widget.focusNode,
          enabled: widget.enabled,
          style: compact
              ? theme.textTheme.bodyMedium?.copyWith(fontSize: 13)
              : null,
          textAlignVertical: TextAlignVertical.center,
          textInputAction: TextInputAction.search,
          onChanged: (value) {
            widget.onChanged?.call(value);
            setState(() {});
          },
          onSubmitted: widget.onSubmitted == null
              ? null
              : (_) => widget.onSubmitted!(),
          decoration: InputDecoration(
            hintText: widget.hintText,
            hintStyle: compact
                ? theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13,
                    color: nyx.muted,
                  )
                : null,
            filled: false,
            isDense: true,
            contentPadding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 12,
              vertical: compact ? 7 : 9,
            ),
            prefixIconConstraints: BoxConstraints(
              minWidth: compact ? 34 : 38,
              minHeight: compact ? 34 : 38,
            ),
            suffixIconConstraints: BoxConstraints(
              minWidth: compact ? 32 : 36,
              minHeight: compact ? 32 : 36,
            ),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            prefixIcon: ExcludeSemantics(
              child: Icon(
                Icons.search_rounded,
                size: compact ? 17 : 19,
                color: _focused ? nyx.accent : nyx.muted,
              ),
            ),
            suffixIcon: hasText && widget.enabled
                ? IconButton(
                    tooltip: widget.clearTooltip ??
                        NyxStrings.tr(context, '清空搜索', 'Clear search'),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    onPressed: _handleClear,
                    icon: Icon(
                      Icons.close_rounded,
                      size: compact ? 16 : 18,
                      color: nyx.muted,
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

/// Centered tonal card for empty workshops, lists, or filtered states.
class NyxEmptyStateCard extends StatelessWidget {
  const NyxEmptyStateCard({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.primaryAction,
    this.secondaryAction,
  });

  final IconData icon;
  final String title;
  final String? description;
  final Widget? primaryAction;
  final Widget? secondaryAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = NyxSurfaceTokens.of(theme);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Material(
            color: colors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(
                color: nyx.border.withValues(alpha: 0.85),
                width: 0.9,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Icon(icon, size: 28, color: nyx.muted),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (description != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      description!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: nyx.muted,
                        height: 1.45,
                      ),
                    ),
                  ],
                  if (primaryAction != null) ...[
                    const SizedBox(height: 20),
                    primaryAction!,
                  ],
                  if (secondaryAction != null) ...[
                    const SizedBox(height: 8),
                    secondaryAction!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tonal notice banner with icon and optional trailing actions.
class NyxNoticeBanner extends StatelessWidget {
  const NyxNoticeBanner({
    super.key,
    required this.message,
    this.actions = const [],
    this.icon,
    this.informational = false,
  });

  final String message;
  final List<Widget> actions;
  final IconData? icon;
  final bool informational;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bgColor = informational
        ? colors.surfaceContainerHigh
        : colors.errorContainer.withValues(alpha: 0.45);
    final borderColor = informational
        ? colors.outlineVariant
        : colors.error.withValues(alpha: 0.4);
    final iconColor = informational ? colors.primary : colors.error;
    return Semantics(
      liveRegion: true,
      child: Material(
        color: bgColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: borderColor, width: 0.9),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      icon ??
                          (informational
                              ? Icons.info_outline_rounded
                              : Icons.warning_amber_rounded),
                      size: 18,
                      color: iconColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 4,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
