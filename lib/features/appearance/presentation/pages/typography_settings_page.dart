// 组装字体与高亮设置页面，保留标准触控密度并转发阅读排版变更。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../widgets/typography_settings_controls.dart';
import '../../domain/models/appearance_defaults.dart';

class TypographySettingsPage extends StatelessWidget {
  const TypographySettingsPage({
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
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
    ),
    child: NyxPageScaffold(
      title: NyxStrings.tr(context, '字体与高亮', 'Typography & Colors'),
      body: TypographySettingsControls(
        onReadingSizeChanged: onReadingSizeChanged,
        onLineHeightChanged: onLineHeightChanged,
        onReadingFontChanged: onReadingFontChanged,
        onResetLineHeight: onResetLineHeight,
        error: error,
        onRetry: onRetry,
      ),
    ),
  );
}
