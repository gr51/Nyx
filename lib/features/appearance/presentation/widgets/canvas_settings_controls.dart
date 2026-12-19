// 展示持久化画布设置并只回传显式编辑，不在页面保留预览副本。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

import '../../domain/models/appearance_defaults.dart';
import 'appearance_controls.dart';
import 'appearance_page_body.dart';
import 'appearance_preview.dart';
import 'appearance_backdrop.dart';
import 'background_image_controls.dart';

class CanvasSettingsControls extends StatelessWidget {
  const CanvasSettingsControls({
    super.key,
    required this.onBackgroundChanged,
    required this.onDimChanged,
    required this.onBlurChanged,
    this.error,
    this.onRetry,
  });
  final ValueChanged<AppearanceBackground> onBackgroundChanged;
  final ValueChanged<double> onDimChanged;
  final ValueChanged<double> onBlurChanged;
  final String? error;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => AppearanceStickyPreviewLayout(
    preview: const AppearancePreview(),
    children: [
      const BackgroundImageControls(),
      if (error != null)
        AppearanceErrorBanner(message: error!, onRetry: onRetry),
      CanvasControlPanel(
        onBackgroundChanged: onBackgroundChanged,
        onDimChanged: onDimChanged,
        onBlurChanged: onBlurChanged,
      ),
    ],
  );
}

class CanvasControlPanel extends StatelessWidget {
  const CanvasControlPanel({
    super.key,
    required this.onBackgroundChanged,
    required this.onDimChanged,
    required this.onBlurChanged,
  });
  final ValueChanged<AppearanceBackground> onBackgroundChanged;
  final ValueChanged<double> onDimChanged;
  final ValueChanged<double> onBlurChanged;
  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return AppearanceControlPanel(
      children: [
        AppearanceSectionHeading(s.text('背景预设', 'Background Presets')),
        NyxSegmentedControl<AppearanceBackground>(
          segments: [
            for (final background in AppearanceBackground.values)
              NyxSegment(
                value: background,
                label: background.labelFor(NyxStrings.of(context)),
              ),
          ],
          selected: context.nyx.background,
          onChanged: onBackgroundChanged,
        ),
        AppearanceSlider(
          label: s.text('背景暗化遮罩', 'Background Dim'),
          value: context.nyx.backgroundDim,
          min: 0,
          max: 75,
          divisions: 75,
          formatValue: (value) => '${value.round()}%',
          onChanged: onDimChanged,
        ),
        AppearanceSlider(
          label: s.text('背景高斯模糊', 'Background Blur'),
          value: context.nyx.backgroundBlur,
          min: 0,
          max: 20,
          divisions: 20,
          formatValue: (value) =>
              s.text('${value.round()} 像素', '${value.round()} px'),
          onChanged: onBlurChanged,
        ),
      ],
    );
  }
}
