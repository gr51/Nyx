// 组装自定义样式与脚本草稿页面及内置预览入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../widgets/custom_style_editor.dart';

class CustomStylePage extends StatelessWidget {
  const CustomStylePage({super.key});

  @override
  Widget build(BuildContext context) => const NyxPageScaffold(
    title: '自定义样式与脚本',
    actions: [CustomStylePreviewAction()],
    body: CustomStyleEditor(),
  );
}
