// 提供可换行的本机字体类别选择，不下载外部字体。
import 'package:material_ui/material_ui.dart';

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
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final font in ReadingFont.values)
            ChoiceChip(
              selected: selected == font,
              onSelected: onChanged == null ? null : (_) => onChanged!(font),
              label: Text(switch (font) {
                ReadingFont.system => '系统默认',
                ReadingFont.sansSerif => '无衬线',
                ReadingFont.serif => '衬线',
                ReadingFont.monospace => '等宽',
              }),
            ),
        ],
      ),
    ],
  );
}
