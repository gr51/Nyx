// 提供角色卡版本与世界书条件的现代底部抽屉筛选胶囊。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';

/// Bottom-sheet filter pill for card format and embedded lorebook.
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
    final s = NyxStrings.of(context);
    final active = selected != LibraryFilter.all;
    final label = switch (selected) {
      LibraryFilter.all => s.text('类型', 'Type'),
      LibraryFilter.v3 => s.text('V3 角色卡', 'V3 Cards'),
      LibraryFilter.v2 => s.text('V2 角色卡', 'V2 Cards'),
      LibraryFilter.v1 => s.text('V1 角色卡', 'V1 Cards'),
      LibraryFilter.lorebook => s.text('含世界书', 'With Lorebook'),
    };
    final options = <NyxSelectOption<LibraryFilter>>[
      NyxSelectOption(
        value: LibraryFilter.all,
        label: s.text('全部类型', 'All Types'),
        subtitle: s.text('显示所有格式的角色卡', 'Show character cards of all formats'),
      ),
      NyxSelectOption(
        value: LibraryFilter.v3,
        label: s.text('V3 角色卡', 'V3 Cards'),
        subtitle: s.text('仅显示 V3 规范角色卡', 'Only show V3 spec character cards'),
      ),
      NyxSelectOption(
        value: LibraryFilter.v2,
        label: s.text('V2 角色卡', 'V2 Cards'),
        subtitle: s.text('仅显示 V2 规范角色卡', 'Only show V2 spec character cards'),
      ),
      NyxSelectOption(
        value: LibraryFilter.v1,
        label: s.text('V1 角色卡', 'V1 Cards'),
        subtitle: s.text('仅显示 V1 规范角色卡', 'Only show V1 spec character cards'),
      ),
      NyxSelectOption(
        value: LibraryFilter.lorebook,
        label: s.text('含世界书', 'With Lorebook'),
        subtitle: s.text(
          '仅显示内嵌世界书条目的角色卡',
          'Only show cards with embedded lorebook entries',
        ),
      ),
    ];

    return NyxSelectPill<LibraryFilter>(
      title: s.text('筛选类型', 'Filter by Type'),
      label: label,
      selected: selected,
      options: options,
      onChanged: onChanged,
      active: active,
      leadingIcon: NyxIcons.filter,
    );
  }
}
