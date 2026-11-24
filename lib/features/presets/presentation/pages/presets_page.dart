// 组装预设与提示词栈页面，展示真实空状态、结构说明与导入入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/presets/presentation/widgets/preset_selector_preview.dart';
import 'package:nyx/features/presets/presentation/widgets/presets_empty_state.dart';
import 'package:nyx/features/presets/presentation/widgets/prompt_stack_preview.dart';

/// 预设与提示词栈资产页。当前只呈现真实空态与设计中的结构。
class PresetsPage extends StatelessWidget {
  const PresetsPage({super.key, required this.onImport});

  /// 仅向上请求打开导入流程；页面不选择文件或应用预设。
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return NyxPageScaffold(
      title: '预设与提示词栈',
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
          PresetsEmptyState(),
          SizedBox(height: 24),
          PresetSelectorPreview(),
          SizedBox(height: 16),
          PromptStackPreview(),
        ],
      ),
    );
  }
}
