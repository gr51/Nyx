// 组装用户人设页面，展示当前尚未选择人设的本地预览。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/personas/presentation/widgets/persona_empty_selection.dart';

/// The user's own persona, shown as an unselected local preview.
class PersonasPage extends StatelessWidget {
  const PersonasPage({super.key});

  @override
  Widget build(BuildContext context) {
    return NyxPageScaffold(
      title: '人设',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: const [PersonaEmptySelection()],
      ),
    );
  }
}
