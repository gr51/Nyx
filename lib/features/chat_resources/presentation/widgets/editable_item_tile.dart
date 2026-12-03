// 草稿列表中的一行：标题与摘要、可选的拖动手柄和启用开关，点按进入编辑。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class EditableItemTile extends StatelessWidget {
  const EditableItemTile({
    super.key,
    required this.title,
    required this.onTap,
    this.summary = '',
    this.enabled = true,
    this.index,
    this.onToggle,
    this.contentPadding,
  });

  final String title;

  /// One line below the title; empty shows none.
  final String summary;
  final bool enabled;

  /// Position in the reorderable list this tile belongs to. Null leaves out
  /// the drag handle, for a list that is not in an order to change.
  final int? index;
  final VoidCallback onTap;

  /// Null leaves out the switch, for an item that is always on.
  final ValueChanged<bool>? onToggle;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final index = this.index;
    final onToggle = this.onToggle;
    return Material(
      type: MaterialType.transparency,
      child: ListTile(
        contentPadding:
            contentPadding ??
            EdgeInsets.only(left: index == null ? 20 : 4, right: 12),
        horizontalTitleGap: 4,
        leading: index == null
            ? null
            : ReorderableDragStartListener(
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
          opacity: enabled ? 1 : 0.5,
          duration: NyxMotion.duration(context),
          curve: NyxMotion.curve,
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        subtitle: summary.isEmpty
            ? null
            : AnimatedOpacity(
                opacity: enabled ? 1 : 0.6,
                duration: NyxMotion.duration(context),
                curve: NyxMotion.curve,
                child: Text(
                  summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
        onTap: onTap,
        trailing: onToggle == null
            ? null
            : Semantics(
                label: '启用$title',
                child: Switch(value: enabled, onChanged: onToggle),
              ),
      ),
    );
  }
}
