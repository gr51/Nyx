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
  });
  final String label;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String Function(double) formatValue;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final formatted = formatValue(value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: AppearanceSectionHeading(label, detail: formatted),
        ),
        Semantics(
          label: label,
          child: Slider(
            min: min,
            max: max,
            divisions: divisions,
            value: value,
            label: formatted,
            semanticFormatterCallback: formatValue,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
