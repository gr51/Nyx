// 组装气泡与排版页面，并向外转发阅读布局变更。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../widgets/bubble_layout_controls.dart';

class BubbleLayoutPage extends StatelessWidget {
  const BubbleLayoutPage({super.key, required this.onLayoutChanged});

  final ValueChanged<NyxLayoutMode> onLayoutChanged;

  @override
  Widget build(BuildContext context) => NyxPageScaffold(
    title: '气泡与排版',
    body: BubbleLayoutControls(onLayoutChanged: onLayoutChanged),
  );
}
