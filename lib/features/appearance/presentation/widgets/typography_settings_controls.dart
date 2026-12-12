// 提供阅读字号调整及行高、引用和动作文字颜色的即时预览控件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import 'appearance_controls.dart';
import 'appearance_page_body.dart';
import 'appearance_preview.dart';
import 'preview_color_control.dart';
import 'reading_font_selector.dart';
import '../../domain/models/appearance_defaults.dart';

class TypographySettingsControls extends StatefulWidget {
  const TypographySettingsControls({
    super.key,
    required this.onReadingSizeChanged,
    required this.onLineHeightChanged,
    required this.onReadingFontChanged,
    required this.onResetLineHeight,
    this.error,
    this.onRetry,
  });

  final ValueChanged<double> onReadingSizeChanged;
  final ValueChanged<double> onLineHeightChanged;
  final ValueChanged<ReadingFont> onReadingFontChanged;
  final VoidCallback onResetLineHeight;
  final String? error;
  final VoidCallback? onRetry;
  @override
  State<TypographySettingsControls> createState() =>
      _TypographySettingsControlsState();
}

class _TypographySettingsControlsState
    extends State<TypographySettingsControls> {
  PreviewInk _quote = PreviewInk.body;
  PreviewInk _action = PreviewInk.muted;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final colors = Theme.of(context).colorScheme;
    final fontSize = context.nyx.readingSize;
    return AppearanceStickyPreviewLayout(
      preview: AppearancePreview(
        quoteColor: _quote.resolve(colors),
        actionColor: _action.resolve(colors),
      ),
      children: [
        if (widget.error != null)
          AppearanceErrorBanner(message: widget.error!, onRetry: widget.onRetry),
        AppearanceControlPanel(
          children: [
            ReadingFontSelector(
              selected: context.nyx.readingFont,
              onChanged: widget.onReadingFontChanged,
            ),
            AppearanceSlider(
              label: s.text('正文字号', 'Font Size'),
              value: fontSize.clamp(nyxMinReadingSize, nyxMaxReadingSize),
              min: nyxMinReadingSize,
              max: nyxMaxReadingSize,
              divisions:
                  ((nyxMaxReadingSize - nyxMinReadingSize) / nyxReadingSizeStep)
                      .round(),
              formatValue: (value) => s.text(
                '${value.toStringAsFixed(1)} 像素',
                '${value.toStringAsFixed(1)} px',
              ),
              onChanged: widget.onReadingSizeChanged,
            ),
            AppearanceSlider(
              label: s.text('正文行高', 'Line Height'),
              value: context.nyx.lineHeight ?? 1.68,
              min: 1.35,
              max: 2.1,
              formatValue: (value) => value.toStringAsFixed(2),
              onChanged: widget.onLineHeightChanged,
            ),
            if (context.nyx.lineHeight != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: widget.onResetLineHeight,
                  child: Text(s.text('恢复排版默认行高', 'Reset Default Line Height')),
                ),
              ),
          ],
        ),
        AppearanceControlPanel(
          children: [
            AppearanceSectionHeading(
              s.text('预览配色', 'Preview Colors'),
              detail: s.text('仅影响本页预览', 'Preview only'),
            ),
            PreviewColorControl(
              label: s.text('引号对话高亮色 (“…”)', 'Dialogue Quote Color ("…")'),
              selected: _quote,
              onChanged: (value) => setState(() => _quote = value),
            ),
            PreviewColorControl(
              label: s.text('动作斜体配色 (*…*)', 'Action Italic Color (*…*)'),
              selected: _action,
              onChanged: (value) => setState(() => _action = value),
            ),
          ],
        ),
      ],
    );
  }
}
