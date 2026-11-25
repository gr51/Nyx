// 选择新对话开场白，并预览当前会话中的宏展开结果。
import 'package:material_ui/material_ui.dart';

class ChatGreetingButton extends StatelessWidget {
  const ChatGreetingButton({
    super.key,
    required this.index,
    required this.count,
    required this.onPressed,
  });

  final int index;
  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: TextButton.icon(
        key: const Key('chat-greeting-picker'),
        onPressed: onPressed,
        icon: const Icon(Icons.waving_hand_outlined, size: 18),
        label: Text(index < 0 ? '选择开场白' : '开场白 ${index + 1} / $count'),
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    ),
  );
}

class ChatGreetingPicker extends StatelessWidget {
  const ChatGreetingPicker({
    super.key,
    required this.choices,
    required this.previews,
    required this.selectedIndex,
    required this.onSelect,
  });

  final List<String> choices;
  final List<String> previews;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text('选择开场白', style: theme.textTheme.titleMedium),
                ),
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            itemCount: choices.length,
            itemBuilder: (context, index) {
              final selected = index == selectedIndex;
              final preview = previews[index].isEmpty
                  ? '无开场白'
                  : previews[index];
              return Semantics(
                selected: selected,
                inMutuallyExclusiveGroup: true,
                child: ListTile(
                  key: ValueKey('chat-greeting-choice:$index'),
                  title: Text(index == 0 ? '默认开场白' : '替代开场白 $index'),
                  subtitle: Text(
                    preview,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  isThreeLine: true,
                  selected: selected,
                  trailing: selected
                      ? const ExcludeSemantics(child: Icon(Icons.check_rounded))
                      : null,
                  onTap: () => onSelect(index),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
