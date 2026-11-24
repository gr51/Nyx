// 管理气泡圆角、模糊和网页卡片预览，并提供阅读布局切换。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import 'appearance_controls.dart';
import 'appearance_page_body.dart';
import 'appearance_preview.dart';
import 'reading_layout_selector.dart';

class BubbleLayoutControls extends StatefulWidget {
  const BubbleLayoutControls({super.key, required this.onLayoutChanged});

  final ValueChanged<NyxLayoutMode> onLayoutChanged;

  @override
  State<BubbleLayoutControls> createState() => _BubbleLayoutControlsState();
}

class _BubbleLayoutControlsState extends State<BubbleLayoutControls> {
  double _radius = 18;
  double _blur = 14;
  bool _passthrough = true;

  @override
  Widget build(BuildContext context) => AppearancePageBody(
    children: [
      AppearancePreview(
        bubbleRadius: _radius,
        bubbleBlur: _blur,
        transparentCard: _passthrough,
      ),
      AppearanceControlPanel(
        children: [
          const AppearanceSectionHeading('阅读排版'),
          ReadingLayoutSelector(onChanged: widget.onLayoutChanged),
          AppearanceSlider(
            label: '气泡圆角',
            value: _radius,
            min: 4,
            max: 26,
            divisions: 22,
            formatValue: (value) => '${value.round()} 像素',
            onChanged: (value) => setState(() => _radius = value),
          ),
          AppearanceSlider(
            label: '毛玻璃模糊度',
            value: _blur,
            min: 0,
            max: 24,
            divisions: 24,
            formatValue: (value) => '${value.round()} 像素',
            onChanged: (value) => setState(() => _blur = value),
          ),
          const Divider(height: 1),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('网页卡片透明接管'),
            value: _passthrough,
            onChanged: (value) => setState(() => _passthrough = value),
          ),
        ],
      ),
    ],
  );
}
