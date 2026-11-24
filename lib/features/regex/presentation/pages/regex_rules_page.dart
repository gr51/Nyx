// 组装正则资产页，展示规则结构说明并向上转发导入请求。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/regex/presentation/widgets/regex_rule_structure.dart';
import 'package:nyx/features/regex/presentation/widgets/regex_rules_guide.dart';

/// Regex asset page. It only describes the future rule and timing structure;
/// rule execution, import and persistence are owned by later layers.
class RegexRulesPage extends StatelessWidget {
  const RegexRulesPage({super.key, required this.onImport});

  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return NyxPageScaffold(
      title: '正则',
      actions: [TextButton(onPressed: onImport, child: const Text('+ 导入'))],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: const [
          RegexRulesGuide(),
          SizedBox(height: 12),
          RegexRuleStructure(),
        ],
      ),
    );
  }
}
