// 提供外观设置共用的分区标题、控制面板与滑块等基础控件。
import 'package:material_ui/material_ui.dart';

class AppearanceSectionHeading extends StatelessWidget {
  const AppearanceSectionHeading(this.title, {super.key, this.detail});
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) => Wrap(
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
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
    ],
  );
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
    final formatted = _formatValue(value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: AppearanceSectionHeading(label, detail: formatted),
        ),
        Tooltip(
          message: '$label：$formatted$tooltipSuffix',
          excludeFromSemantics: true,
          child: Slider(
            min: min,
            max: max,
            divisions: divisions,
            value: value,
            label: label,
            semanticFormatterCallback: _formatValue,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
