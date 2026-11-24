// 提供全部、版本与世界书条件的角色库筛选标签。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';

const _tabs = <(LibraryFilter, String)>[
  (LibraryFilter.all, '全部'),
  (LibraryFilter.v3, 'V3 角色卡'),
  (LibraryFilter.v2, 'V2 角色卡'),
  (LibraryFilter.lorebook, '含世界书'),
];

/// Editorial filter tabs. Selection stays page-local; no cards are faked.
class LibraryFilterTabs extends StatelessWidget {
  const LibraryFilterTabs({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final LibraryFilter selected;
  final ValueChanged<LibraryFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Semantics(
      label: '角色筛选',
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        primary: false,
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            for (final (value, label) in _tabs) ...[
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Semantics(
                  button: true,
                  selected: value == selected,
                  child: ChoiceChip(
                    label: Text(label),
                    selected: value == selected,
                    onSelected: (_) => onChanged(value),
                    showCheckmark: false,
                    selectedColor: colors.primaryContainer,
                    labelStyle: theme.textTheme.labelMedium?.copyWith(
                      color: value == selected
                          ? colors.onPrimaryContainer
                          : colors.onSurfaceVariant,
                      fontWeight: value == selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
