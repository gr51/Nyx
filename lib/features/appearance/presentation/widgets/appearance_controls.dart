// 提供外观设置共用的分区标题、控制面板与滑块等基础控件。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

class AppearanceSectionHeading extends StatelessWidget {
  const AppearanceSectionHeading(
    this.title, {
    super.key,
    this.detail,
    this.trailing,
  });
  final String title;
  final String? detail;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final content = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 4,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (detail case final value?)
          Text(
            value,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
    if (trailing == null) return content;
    return Row(
      children: [
        Expanded(child: content),
        trailing!,
      ],
    );
  }
}

class AppearanceResetButton extends StatelessWidget {
  const AppearanceResetButton({
    super.key,
    required this.onPressed,
    this.tooltip,
  });

  final VoidCallback? onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip:
          tooltip ?? NyxStrings.tr(context, '重置为默认', 'Reset to default'),
      onPressed: onPressed,
      constraints: const BoxConstraints.tightFor(width: 38, height: 38),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        foregroundColor: colors.onSurfaceVariant,
        disabledForegroundColor: colors.onSurfaceVariant.withValues(alpha: 0.35),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      icon: const Icon(Icons.restart_alt_rounded, size: 17),
    );
  }
}

class AppearanceControlPanel extends StatelessWidget {
  const AppearanceControlPanel({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: children,
      ),
    ),
  );
}

class AppearanceSlider extends StatelessWidget {
  const AppearanceSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    this.divisions,
    required this.formatValue,
    required this.onChanged,
    this.valueSuffix = '',
    this.tooltipSuffix = '',
  });
  final String label;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String Function(double) formatValue;
  final ValueChanged<double> onChanged;

  /// 追加到显示值及播读值的单位或说明，包含所需的空格与标点。
  final String valueSuffix;

  /// 仅追加到滑块工具提示的说明，包含所需的空格与标点。
  final String tooltipSuffix;

  String _formatValue(double current) => '${formatValue(current)}$valueSuffix';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final clamped = value.clamp(min, max).toDouble();
    final formatted = _formatValue(clamped);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  formatted,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
        Semantics(
          label: label,
          child: Tooltip(
            message: '$label：$formatted$tooltipSuffix',
            excludeFromSemantics: true,
            child: Slider(
              min: min,
              max: max,
              divisions: divisions,
              value: clamped,
              label: formatted,
              semanticFormatterCallback: _formatValue,
              onChanged: (next) {
                if (divisions != null && next != clamped) {
                  HapticFeedback.selectionClick();
                }
                onChanged(next);
              },
            ),
          ),
        ),
      ],
    );
  }
}

class AppearanceErrorBanner extends StatelessWidget {
  const AppearanceErrorBanner({
    super.key,
    required this.message,
    this.onRetry,
  });

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: colors.onErrorContainer,
    );
    return Card(
      color: colors.errorContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.error.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Icon(Icons.error_outline_rounded, size: 18, color: colors.error),
                Flexible(child: Text(message, style: textStyle)),
              ],
            ),
            if (onRetry != null)
              TextButton(
                onPressed: onRetry,
                child: Text(NyxStrings.of(context).retry),
              ),
          ],
        ),
      ),
    );
  }
}
