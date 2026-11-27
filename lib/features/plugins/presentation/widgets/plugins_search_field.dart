// 提供插件名称或 ID 搜索、输入提交与清空交互，不直接访问文件目录。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

class PluginsSearchField extends StatelessWidget {
  const PluginsSearchField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onClear,
    required this.onSubmit,
    required this.hasQuery,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback onSubmit;
  final bool hasQuery;

  @override
  Widget build(BuildContext context) => NyxSearchCapsule(
    controller: controller,
    focusNode: focusNode,
    hintText: '搜索插件名称或 ID',
    onChanged: onChanged,
    onSubmitted: onSubmit,
    onClear: onClear,
    hasQuery: hasQuery,
  );
}
