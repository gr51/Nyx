// 预设条目列表中的一行：拖动排序、开关与摘要，点按进入编辑。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

import '../../domain/models/preset_prompt.dart';
import 'preset_labels.dart';

class PresetPromptTile extends StatelessWidget {
  const PresetPromptTile({
    super.key,
    required this.prompt,
    required this.index,
    required this.onTap,
    required this.onToggle,
  });

  final PresetPrompt prompt;

  /// Position in the reorderable list this tile belongs to.
  final int index;
  final VoidCallback onTap;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final summary = presetPromptSummary(prompt);
    final alwaysOn = prompt.slot == PresetSlot.history;
    return Material(
      type: MaterialType.transparency,
      child: ListTile(
        contentPadding: const EdgeInsets.only(left: 4, right: 12),
        horizontalTitleGap: 4,
        leading: ReorderableDragStartListener(
          index: index,
          child: Tooltip(
            message: '拖动排序',
            child: SizedBox.square(
              dimension: 48,
              child: Icon(
                Icons.drag_indicator,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        title: AnimatedOpacity(
          opacity: prompt.enabled ? 1 : 0.5,
          duration: NyxMotion.duration(context),
          curve: NyxMotion.curve,
          child: Text(
            prompt.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        subtitle: summary.isEmpty
            ? null
            : Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: onTap,
        trailing: alwaysOn
            ? null
            : Semantics(
                label: '启用${prompt.name}',
                child: Switch(value: prompt.enabled, onChanged: onToggle),
              ),
      ),
    );
  }
}
