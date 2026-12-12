// 组合主题分区标题与预设网格，提供外观主题选择区域。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import 'appearance_controls.dart';
import 'appearance_theme_grid.dart';

class AppearancePresetSection extends StatelessWidget {
  const AppearancePresetSection({super.key, required this.onSelect});

  final ValueChanged<NyxTheme> onSelect;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      AppearanceSectionHeading(NyxStrings.tr(context, '主题', 'Themes')),
      AppearanceThemeGrid(onSelect: onSelect),
    ],
  );
}
