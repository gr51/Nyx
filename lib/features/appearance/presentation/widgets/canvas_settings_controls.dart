// 展示持久化画布设置并只回传显式编辑，不在页面保留预览副本。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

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
  Widget build(BuildContext context) => AppearancePageBody(
    children: [
      const AppearancePreview(),
      const BackgroundImageControls(),
      if (error != null)
        ListTile(
          title: Text(error!),
          trailing: TextButton(onPressed: onRetry, child: const Text('重试')),
        ),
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
  Widget build(BuildContext context) => AppearanceControlPanel(
    children: [
      const AppearanceSectionHeading('背景预设'),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final background in AppearanceBackground.values)
            ChoiceChip(
              label: Text(background.label),
              selected: context.nyx.background == background,
              onSelected: (_) => onBackgroundChanged(background),
            ),
        ],
      ),
      AppearanceSlider(
        label: '背景暗化遮罩',
        value: context.nyx.backgroundDim,
        min: 0,
        max: 75,
        divisions: 75,
        formatValue: (value) => '${value.round()}%',
        onChanged: onDimChanged,
      ),
      AppearanceSlider(
        label: '背景高斯模糊',
        value: context.nyx.backgroundBlur,
        min: 0,
        max: 20,
        divisions: 20,
        formatValue: (value) => '${value.round()} 像素',
        onChanged: onBlurChanged,
      ),
    ],
  );
}
