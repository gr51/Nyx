// 组装画布与背景设置页面，承载背景效果预览控件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../widgets/canvas_settings_controls.dart';

class CanvasSettingsPage extends StatelessWidget {
  const CanvasSettingsPage({super.key});

  @override
  Widget build(BuildContext context) =>
      const NyxPageScaffold(title: '画布与背景', body: CanvasSettingsControls());
}
