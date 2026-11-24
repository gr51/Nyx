// 管理背景预设、暗化和模糊的页面内状态，并即时展示画布预览。
import 'package:material_ui/material_ui.dart';

import 'appearance_controls.dart';
import 'appearance_page_body.dart';
import 'appearance_preview.dart';
import 'preview_background.dart';

class CanvasSettingsControls extends StatefulWidget {
  const CanvasSettingsControls({super.key});
  @override
  State<CanvasSettingsControls> createState() => _CanvasSettingsControlsState();
}

class _CanvasSettingsControlsState extends State<CanvasSettingsControls> {
  PreviewBackground _background = PreviewBackground.plain;
  double _dim = 0;
  double _blur = 0;

  @override
  Widget build(BuildContext context) => AppearancePageBody(
    children: [
      AppearancePreview(
        background: _background,
        backgroundDim: _dim,
        backgroundBlur: _blur,
      ),
      AppearanceControlPanel(
        children: [
          const AppearanceSectionHeading('背景预设'),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final background in PreviewBackground.values)
                ChoiceChip(
                  label: Text(background.label),
                  selected: _background == background,
                  onSelected: (_) => setState(() => _background = background),
                ),
            ],
          ),
          const AppearanceSectionHeading('自定义背景图', detail: '暂未开放'),
          const Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(onPressed: null, child: Text('上传图片')),
          ),
          AppearanceSlider(
            label: '背景暗化遮罩',
            value: _dim,
            min: 0,
            max: 75,
            divisions: 75,
            formatValue: (value) => '${value.round()}%',
            onChanged: (value) => setState(() => _dim = value),
          ),
          AppearanceSlider(
            label: '背景高斯模糊',
            value: _blur,
            min: 0,
            max: 20,
            divisions: 20,
            formatValue: (value) => '${value.round()} 像素',
            onChanged: (value) => setState(() => _blur = value),
          ),
        ],
      ),
    ],
  );
}
