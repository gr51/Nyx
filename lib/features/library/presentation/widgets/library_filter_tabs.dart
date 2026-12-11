// 提供角色卡版本与世界书条件的现代底部抽屉筛选胶囊。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';

const _options = <NyxSelectOption<LibraryFilter>>[
  NyxSelectOption(
    value: LibraryFilter.all,
    label: '全部类型',
    subtitle: '显示所有格式的角色卡',
  ),
  NyxSelectOption(
    value: LibraryFilter.v3,
    label: 'V3 角色卡',
    subtitle: '仅显示 V3 规范角色卡',
  ),
  NyxSelectOption(
    value: LibraryFilter.v2,
    label: 'V2 角色卡',
    subtitle: '仅显示 V2 规范角色卡',
  ),
  NyxSelectOption(
    value: LibraryFilter.lorebook,
    label: '含世界书',
    subtitle: '仅显示内嵌世界书条目的角色卡',
  ),
];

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
    final active = selected != LibraryFilter.all;
    final label = switch (selected) {
      LibraryFilter.all => '类型',
      LibraryFilter.v3 => 'V3 角色卡',
      LibraryFilter.v2 => 'V2 角色卡',
      LibraryFilter.lorebook => '含世界书',
    };

    return NyxSelectPill<LibraryFilter>(
      title: '筛选类型',
      label: label,
      selected: selected,
      options: _options,
      onChanged: onChanged,
      active: active,
      leadingIcon: NyxIcons.filter,
    );
  }
}
