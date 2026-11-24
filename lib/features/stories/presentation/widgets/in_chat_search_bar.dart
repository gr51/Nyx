// 提供对话内搜索输入、匹配数和关闭入口，搜索行为交由调用方处理。
import 'package:material_ui/material_ui.dart';

class InChatSearchBar extends StatelessWidget {
  const InChatSearchBar({
    super.key,
    required this.onQueryChanged,
    required this.onClose,
    this.controller,
    this.autofocus = false,
    this.matchCount,
  });

  final ValueChanged<String> onQueryChanged;
  final VoidCallback onClose;
  final TextEditingController? controller;
  final bool autofocus;
  final int? matchCount;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 8, 4),
        child: Row(
          children: [
            const Icon(Icons.search_rounded, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: controller,
                autofocus: autofocus,
                onChanged: onQueryChanged,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  labelText: '搜索当前对话内容',
                  floatingLabelBehavior: FloatingLabelBehavior.never,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            if (matchCount != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 4),
                child: Text(
                  '$matchCount',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
            IconButton(
              tooltip: '关闭搜索',
              onPressed: onClose,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}
