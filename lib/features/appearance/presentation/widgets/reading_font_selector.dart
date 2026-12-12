// 提供本机字体类别分段选择，不下载外部字体。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        AppearanceSectionHeading(s.text('正文字体', 'Body Font')),
        NyxSegmentedControl<ReadingFont>(
          segments: [
            for (final font in ReadingFont.values)
              NyxSegment(
                value: font,
                label: switch (font) {
                  ReadingFont.system => s.text('系统默认', 'System'),
                  ReadingFont.sansSerif => s.text('无衬线', 'Sans'),
                  ReadingFont.serif => s.text('衬线', 'Serif'),
                  ReadingFont.monospace => s.text('等宽', 'Mono'),
                },
              ),
          ],
          selected: selected,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
