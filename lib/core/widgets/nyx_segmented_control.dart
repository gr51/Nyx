// 提供统一的扁平圆角矩形分段选择器与紧凑选项条，替代默认球形 SegmentedButton 与零散芯片。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

/// 单个分段选项。
final class NyxSegment<T> {
  const NyxSegment({
    required this.value,
    required this.label,
    this.icon,
    this.semanticsLabel,
  });

  final T value;
  final String label;
  final IconData? icon;
  final String? semanticsLabel;
}

/// 扁平圆角矩形滑槽分段器：选中项以实底卡片浮起，无胶囊球形外框。
class NyxSegmentedControl<T> extends StatelessWidget {
  const NyxSegmentedControl({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.compact = false,
    this.scrollable = false,
  });

  final List<NyxSegment<T>> segments;
  final T selected;
  final ValueChanged<T>? onChanged;
  final bool compact;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = NyxSurfaceTokens.of(theme);
    final duration = NyxMotion.duration(context, NyxMotion.short);
    final enabled = onChanged != null;

    Widget buildItem(NyxSegment<T> segment) {
      final isSelected = segment.value == selected;
      return Semantics(
        button: true,
        selected: isSelected,
        enabled: enabled,
        label: segment.semanticsLabel ?? segment.label,
        child: AnimatedContainer(
          duration: duration,
          curve: NyxMotion.curve,
          decoration: BoxDecoration(
            color: isSelected ? tokens.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: isSelected
                ? Border.all(
                    color: tokens.border.withValues(alpha: 0.9),
                    width: 0.8,
                  )
                : null,
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: tokens.brightness == Brightness.dark
                            ? 0.24
                            : 0.06,
                      ),
                      blurRadius: 4,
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
              onTap: enabled
                  ? () {
                      HapticFeedback.selectionClick();
                      onChanged!(segment.value);
                    }
                  : null,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: compact ? 38 : 44),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 8 : 10,
                    vertical: compact ? 6 : 7,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (segment.icon case final icon?) ...[
                        Icon(
                          icon,
                          size: 15,
                          color: !enabled
                              ? tokens.muted.withValues(alpha: 0.45)
                              : isSelected
                              ? tokens.text
                              : tokens.muted,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          segment.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: !enabled
                                ? tokens.muted.withValues(alpha: 0.45)
                                : isSelected
                                ? tokens.text
                                : tokens.muted,
                            fontWeight: isSelected
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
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

    final trackDecoration = BoxDecoration(
      color: tokens.surfaceAlt,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(
        color: tokens.border.withValues(alpha: 0.75),
        width: 0.8,
      ),
    );

    if (scrollable) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DecoratedBox(
          decoration: trackDecoration,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 3,
              children: [for (final s in segments) buildItem(s)],
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final style = theme.textTheme.labelMedium;
        final textScaler = MediaQuery.textScalerOf(context);
        var maxLabelWidth = 0.0;
        for (final s in segments) {
          final painter = TextPainter(
            text: TextSpan(text: s.label, style: style),
            textDirection: Directionality.of(context),
            textScaler: textScaler,
          )..layout();
          final extra = (s.icon != null ? 20.0 : 0.0) + (compact ? 18.0 : 22.0);
          final w = painter.width + extra;
          if (w > maxLabelWidth) maxLabelWidth = w;
          painter.dispose();
        }
        final needed =
            maxLabelWidth * segments.length + 3.0 * (segments.length - 1) + 8.0;
        final vertical = constraints.maxWidth.isFinite &&
            constraints.maxWidth < needed &&
            segments.length <= 4;

        final items = [for (final s in segments) buildItem(s)];
        return DecoratedBox(
          decoration: trackDecoration,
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
                    children: [for (final item in items) Expanded(child: item)],
                  ),
          ),
        );
      },
    );
  }
}

/// 紧凑圆角选项按钮，用于横向滚动或换行筛选/多选，替代默认粗边框芯片。
class NyxOptionChip extends StatelessWidget {
  const NyxOptionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.compact = false,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = NyxSurfaceTokens.of(theme);
    final enabled = onTap != null;
    final bg = selected ? tokens.accent : tokens.surfaceAlt;
    final fg = selected
        ? tokens.accentText
        : enabled
        ? tokens.text
        : tokens.muted.withValues(alpha: 0.45);
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: label,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: compact ? 32 : 34),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 12,
              vertical: compact ? 5 : 6,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: selected
                    ? tokens.accent
                    : tokens.border.withValues(alpha: 0.75),
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon case final i?) ...[
                  Icon(i, size: 14, color: fg),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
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
