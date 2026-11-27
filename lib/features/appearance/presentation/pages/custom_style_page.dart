// 组装工坊的自定义气泡样式编辑与预览页面。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../widgets/custom_style_editor.dart';

class CustomStylePage extends StatelessWidget {
  const CustomStylePage({super.key});

  @override
  Widget build(BuildContext context) =>
      const NyxPageScaffold(title: '自定义气泡样式', body: CustomStyleEditor());
}
