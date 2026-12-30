// 提供阅读字体、字号与行高调整控件及实时预览。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import 'appearance_controls.dart';
import 'appearance_page_body.dart';
import 'appearance_preview.dart';
import 'reading_font_selector.dart';
import '../../domain/models/appearance_defaults.dart';

class TypographySettingsControls extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final fontSize = context.nyx.readingSize;
    return AppearanceStickyPreviewLayout(
      preview: const AppearancePreview(),
      children: [
        if (error != null)
          AppearanceErrorBanner(message: error!, onRetry: onRetry),
        AppearanceControlPanel(
          children: [
            ReadingFontSelector(
              selected: context.nyx.readingFont,
              onChanged: onReadingFontChanged,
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
              onChanged: onReadingSizeChanged,
            ),
            AppearanceSlider(
              label: s.text('正文行高', 'Line Height'),
              value: context.nyx.lineHeight ?? 1.68,
              min: 1.35,
              max: 2.1,
              formatValue: (value) => value.toStringAsFixed(2),
              onChanged: onLineHeightChanged,
            ),
            if (context.nyx.lineHeight != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: onResetLineHeight,
                  child: Text(s.text('恢复排版默认行高', 'Reset Default Line Height')),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
