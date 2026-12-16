// 选择新对话开场白，支持一键左右切换并预览当前会话中的宏展开结果。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

class ChatGreetingButton extends StatelessWidget {
  const ChatGreetingButton({
    super.key,
    required this.index,
    required this.count,
    required this.onPressed,
    this.onPrevious,
    this.onNext,
  });

  final int index;
  final int count;
  final VoidCallback onPressed;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final colors = Theme.of(context).colorScheme;
    final nyx = context.nyx;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: nyx.border, width: 0.9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (count > 1)
              IconButton(
                tooltip: s.text('上一条开场白', 'Previous greeting'),
                onPressed: onPrevious,
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                visualDensity: VisualDensity.standard,
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.chevron_left_rounded, size: 18),
              ),
            Flexible(
              child: Tooltip(
                message: s.text('选择开场白', 'Choose greeting'),
                excludeFromSemantics: true,
                child: TextButton.icon(
                  key: const Key('chat-greeting-picker'),
                  onPressed: onPressed,
                  icon: const Icon(Icons.waving_hand_outlined, size: 15),
                  label: Text(
                    index < 0
                        ? s.text('选择开场白', 'Choose greeting')
                        : s.text(
                            '开场白 ${index + 1} / $count',
                            'Greeting ${index + 1} / $count',
                          ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    visualDensity: VisualDensity.standard,
                    tapTargetSize: MaterialTapTargetSize.padded,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ),
            ),
            if (count > 1)
              IconButton(
                tooltip: s.text('下一条开场白', 'Next greeting'),
                onPressed: onNext,
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                visualDensity: VisualDensity.standard,
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.chevron_right_rounded, size: 18),
              ),
          ],
        ),
      ),
    );
  }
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
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Column(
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
                    child: Text(
                      s.text('选择开场白', 'Choose greeting'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: s.text('关闭开场白选择', 'Close greeting picker'),
                  onPressed: () => Navigator.of(context).pop(),
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  visualDensity: VisualDensity.standard,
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
                    ? s.text('无开场白', 'No greeting')
                    : previews[index];
                return Semantics(
                  selected: selected,
                  inMutuallyExclusiveGroup: true,
                  child: ListTile(
                    key: ValueKey('chat-greeting-choice:$index'),
                    title: Text(
                      index == 0
                          ? s.text('默认开场白', 'Default greeting')
                          : s.text('替代开场白 $index', 'Alternate greeting $index'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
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
      ),
    );
  }
}
