// 组装工坊气泡与排版页面，注入全局外观控制器。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../widgets/bubble_layout_controls.dart';

class BubbleLayoutPage extends StatelessWidget {
  const BubbleLayoutPage({super.key, required this.appearance});
  final NyxAppearanceController appearance;
  @override
  Widget build(BuildContext context) => NyxPageScaffold(
    title: '气泡与排版',
    body: BubbleLayoutControls(appearance: appearance),
  );
}
