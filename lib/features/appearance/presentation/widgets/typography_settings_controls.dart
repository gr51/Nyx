// 提供阅读字号调整及行高、引用和动作文字颜色的即时预览控件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import 'appearance_controls.dart';
import 'appearance_page_body.dart';
import 'appearance_preview.dart';
import 'preview_color_control.dart';

class TypographySettingsControls extends StatefulWidget {
  const TypographySettingsControls({
    super.key,
    required this.onReadingSizeChanged,
  });

  final ValueChanged<double> onReadingSizeChanged;
  @override
  State<TypographySettingsControls> createState() =>
      _TypographySettingsControlsState();
}

class _TypographySettingsControlsState
    extends State<TypographySettingsControls> {
  double _lineHeight = 1.68;
  PreviewInk _quote = PreviewInk.body;
  PreviewInk _action = PreviewInk.muted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fontSize = context.nyx.readingSize;
    return AppearancePageBody(
      children: [
        AppearancePreview(
          lineHeight: _lineHeight,
          quoteColor: _quote.resolve(colors),
          actionColor: _action.resolve(colors),
        ),
        AppearanceControlPanel(
          children: [
            AppearanceSlider(
              label: '正文字号',
              value: fontSize.clamp(nyxMinReadingSize, nyxMaxReadingSize),
              min: nyxMinReadingSize,
              max: nyxMaxReadingSize,
              divisions:
                  ((nyxMaxReadingSize - nyxMinReadingSize) / nyxReadingSizeStep)
                      .round(),
              formatValue: (value) => '${value.toStringAsFixed(1)} 像素',
              onChanged: widget.onReadingSizeChanged,
            ),
            AppearanceSlider(
              label: '正文行高',
              value: _lineHeight,
              min: 1.35,
              max: 2.1,
              formatValue: (value) => value.toStringAsFixed(2),
              onChanged: (value) => setState(() => _lineHeight = value),
            ),
            PreviewColorControl(
              label: '引号对话高亮色 (“…”)',
              selected: _quote,
              onChanged: (value) => setState(() => _quote = value),
            ),
            PreviewColorControl(
              label: '动作斜体配色 (*…*)',
              selected: _action,
              onChanged: (value) => setState(() => _action = value),
            ),
          ],
        ),
      ],
    );
  }
}
