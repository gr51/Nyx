// 提供插件名称或 ID 搜索、输入提交与清空交互，不直接访问文件目录。
import 'package:material_ui/material_ui.dart';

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
  Widget build(BuildContext context) => TextField(
    controller: controller,
    focusNode: focusNode,
    textInputAction: TextInputAction.search,
    onChanged: onChanged,
    onSubmitted: (_) => onSubmit(),
    onTapOutside: (_) => onSubmit(),
    decoration: InputDecoration(
      labelText: '搜索插件名称或 ID',
      prefixIcon: const ExcludeSemantics(child: Icon(Icons.search_rounded)),
      suffixIcon: hasQuery
          ? IconButton(
              tooltip: '清空搜索',
              onPressed: onClear,
              icon: const Icon(Icons.close_rounded),
            )
          : null,
    ),
  );
}
