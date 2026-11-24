// 组装世界书资产页，展示空状态、字段结构与上层导入入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/lorebooks/presentation/widgets/lorebooks_empty_state.dart';
import 'package:nyx/features/lorebooks/presentation/widgets/worldbook_preview.dart';

/// 世界书资产页。当前只呈现真实空态与设计中的结构，不持有记录数据。
class LorebooksPage extends StatelessWidget {
  const LorebooksPage({super.key, required this.onImport});

  /// 仅向上请求打开导入流程；页面不选择文件或创建记录。
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return NyxPageScaffold(
      title: '世界书',
      actions: [
        IconButton(
          tooltip: '导入',
          onPressed: onImport,
          icon: const Icon(Icons.add_outlined),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
        children: const [
          LorebooksEmptyState(),
          SizedBox(height: 24),
          WorldbookPreview(),
        ],
      ),
    );
  }
}
