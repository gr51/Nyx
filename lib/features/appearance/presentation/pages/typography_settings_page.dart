// 组装字体与高亮设置页面，并向外转发阅读字号变更。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../widgets/typography_settings_controls.dart';

class TypographySettingsPage extends StatelessWidget {
  const TypographySettingsPage({super.key, required this.onReadingSizeChanged});

  final ValueChanged<double> onReadingSizeChanged;

  @override
  Widget build(BuildContext context) => NyxPageScaffold(
    title: '字体与高亮',
    body: TypographySettingsControls(
      onReadingSizeChanged: onReadingSizeChanged,
    ),
  );
}
