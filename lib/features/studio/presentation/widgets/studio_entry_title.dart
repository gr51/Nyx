// 在空间充足时并排展示工坊标题与当前值，窄屏或大字号时将当前值移到下一行。
import 'package:material_ui/material_ui.dart';

class StudioEntryTitle extends StatelessWidget {
  const StudioEntryTitle({
    super.key,
    required this.title,
    required this.value,
    required this.valueStyle,
  });

  final String title;
  final String? value;
  final TextStyle? valueStyle;

  @override
  Widget build(BuildContext context) {
    final current = value;
    if (current == null) return Text(title);
    final titleStyle = DefaultTextStyle.of(context).style;
    final textScaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    double measure(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textScaler: textScaler,
        textDirection: direction,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final requiredWidth =
            measure(title, titleStyle) +
            12 +
            measure(current, valueStyle).clamp(0, 160);
        final valueText = Text(
          current,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: valueStyle,
        );
        if (requiredWidth > constraints.maxWidth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(title), const SizedBox(height: 4), valueText],
          );
        }
        return Row(
          children: [
            Text(title),
            const SizedBox(width: 12),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: valueText,
              ),
            ),
          ],
        );
      },
    );
  }
}
