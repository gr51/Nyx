// 呈现会话标题角色搜索、归档切换和整理失败恢复入口。
import 'package:material_ui/material_ui.dart';

class ChatHistoryControls extends StatelessWidget {
  const ChatHistoryControls({super.key, required this.query, required this.archivedView,
    required this.enabled, required this.onQueryChanged, required this.onArchivedViewChanged,
    this.loadFailed = false, this.saveFailed = false, this.onRetry});
  final String query;
  final bool archivedView;
  final bool enabled;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<bool> onArchivedViewChanged;
  final bool loadFailed;
  final bool saveFailed;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextFormField(key: const ValueKey('chat-history-search'), initialValue: query,
        enabled: enabled, onChanged: onQueryChanged, textInputAction: TextInputAction.search,
        decoration: const InputDecoration(labelText: '搜索标题或角色',
          prefixIcon: Icon(Icons.search), isDense: true, border: OutlineInputBorder())),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [
        ChoiceChip(key: const ValueKey('chat-history-active'), label: const Text('对话'),
          selected: !archivedView, onSelected: enabled ? (_) => onArchivedViewChanged(false) : null),
        ChoiceChip(key: const ValueKey('chat-history-archived'), label: const Text('已归档'),
          selected: archivedView, onSelected: enabled ? (_) => onArchivedViewChanged(true) : null),
      ]),
      if (loadFailed || saveFailed) ...[
        Semantics(liveRegion: true, child: Text(loadFailed
          ? '无法读取置顶和归档设置。' : '置顶或归档未保存，请重新读取后重试。',
          style: TextStyle(color: Theme.of(context).colorScheme.error))),
        TextButton(onPressed: onRetry, child: const Text('重新读取设置')),
      ],
    ],
  );
}
