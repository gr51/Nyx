// 组装工坊的自定义气泡样式编辑与预览页面。
import 'package:material_ui/material_ui.dart';

import '../widgets/custom_style_editor.dart';
import '../widgets/custom_style_scope.dart';

class CustomStylePage extends StatelessWidget {
  const CustomStylePage({super.key});

  @override
  Widget build(BuildContext context) => CustomStyleEditor(
    controller: CustomStyleScope.maybeOf(context),
  );
}
