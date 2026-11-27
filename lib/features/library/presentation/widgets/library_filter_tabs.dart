// 提供角色卡版本与世界书条件的单行下拉筛选控件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';

const _tabs = <(LibraryFilter, String)>[
  (LibraryFilter.all, '全部类型'),
  (LibraryFilter.v3, 'V3 角色卡'),
  (LibraryFilter.v2, 'V2 角色卡'),
  (LibraryFilter.lorebook, '含世界书'),
];

/// Dropdown filter pill for card format and embedded lorebook.
class LibraryFilterTabs extends StatelessWidget {
  const LibraryFilterTabs({
    super.key,
    required this.selected,
    required this.onChanged,
    this.scrollable = true,
  });

  final LibraryFilter selected;
  final ValueChanged<LibraryFilter> onChanged;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final active = selected != LibraryFilter.all;
    final label = switch (selected) {
      LibraryFilter.all => '类型',
      LibraryFilter.v3 => 'V3 角色卡',
      LibraryFilter.v2 => 'V2 角色卡',
      LibraryFilter.lorebook => '含世界书',
    };

    return PopupMenuButton<LibraryFilter>(
      tooltip: '筛选类型',
      initialValue: selected,
      position: PopupMenuPosition.under,
      onSelected: onChanged,
      itemBuilder: (context) => [
        for (final (value, itemLabel) in _tabs)
          PopupMenuItem<LibraryFilter>(
            value: value,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    itemLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (value == selected) ...[
                  const SizedBox(width: 12),
                  Icon(Icons.check_rounded, size: 17, color: colors.primary),
                ],
              ],
            ),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 34, maxWidth: 160),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: active ? colors.primaryContainer : colors.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active
                  ? colors.primary.withValues(alpha: 0.4)
                  : nyx.border,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: active ? colors.onPrimaryContainer : nyx.text,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 17,
                  color: active ? colors.onPrimaryContainer : nyx.muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
