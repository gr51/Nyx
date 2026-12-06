// 提供本机字体类别分段选择，不下载外部字体。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

import '../../domain/models/appearance_defaults.dart';
import 'appearance_controls.dart';

class ReadingFontSelector extends StatelessWidget {
  const ReadingFontSelector({
    super.key,
    required this.selected,
    required this.onChanged,
  });
  final ReadingFont selected;
  final ValueChanged<ReadingFont>? onChanged;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      const AppearanceSectionHeading('正文字体'),
      NyxSegmentedControl<ReadingFont>(
        segments: [
          for (final font in ReadingFont.values)
            NyxSegment(
              value: font,
              label: switch (font) {
                ReadingFont.system => '系统默认',
                ReadingFont.sansSerif => '无衬线',
                ReadingFont.serif => '衬线',
                ReadingFont.monospace => '等宽',
              },
            ),
        ],
        selected: selected,
        onChanged: onChanged,
      ),
    ],
  );
}
