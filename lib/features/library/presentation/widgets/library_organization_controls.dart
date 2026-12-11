// 提供可换行或横向组合的标签、来源与排序现代底部抽屉选择器。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';

import '../../domain/models/character_card.dart';
import '../view_models/library_view_model.dart';

class LibraryOrganizationControls extends StatelessWidget {
  const LibraryOrganizationControls({
    super.key,
    required this.viewModel,
    this.scrollable = true,
    this.leading,
  });

  final LibraryViewModel viewModel;
  final bool scrollable;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final tag = viewModel.tag;
    final tags = {...viewModel.availableTags, ?tag};
    final sources = [
      TestCharacterSource.builtIn,
      TestCharacterSource.imported,
      if (viewModel.hasTestCharacters ||
          viewModel.source == TestCharacterSource.test)
        TestCharacterSource.test,
    ];
    final items = <Widget>[
      ?leading,
      NyxSelectPill<String>(
        title: '筛选标签',
        label: tag ?? '标签',
        selected: tag ?? '',
        active: tag != null,
        leadingIcon: NyxIcons.tag,
        options: [
          const NyxSelectOption(value: '', label: '全部标签'),
          for (final value in tags) NyxSelectOption(value: value, label: value),
        ],
        onChanged: (value) => viewModel.updateTag(value.isEmpty ? null : value),
      ),
      NyxSelectPill<String>(
        title: '筛选来源',
        label: _sourceLabel(viewModel.source),
        selected: viewModel.source?.name ?? '',
        active: viewModel.source != null,
        options: [
          const NyxSelectOption(value: '', label: '全部来源'),
          for (final source in sources)
            NyxSelectOption(value: source.name, label: _sourceLabel(source)),
        ],
        onChanged: (value) => viewModel.updateSource(
          value.isEmpty ? null : TestCharacterSource.values.byName(value),
        ),
      ),
      NyxSelectPill<LibrarySort>(
        title: '角色排序',
        label: _sortLabel(viewModel.sort),
        selected: viewModel.sort,
        active: viewModel.sort != LibrarySort.libraryOrder,
        leadingIcon: NyxIcons.sort,
        options: [
          for (final sort in LibrarySort.values)
            NyxSelectOption(value: sort, label: _sortLabel(sort)),
        ],
        onChanged: viewModel.updateSort,
      ),
    ];
    return scrollable
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            primary: false,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: items,
            ),
          )
        : Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: items,
          );
  }

  String _sourceLabel(TestCharacterSource? source) => switch (source) {
    null => '来源',
    TestCharacterSource.builtIn => '内置',
    TestCharacterSource.imported => '已导入',
    TestCharacterSource.test => '测试',
  };

  String _sortLabel(LibrarySort sort) => switch (sort) {
    LibrarySort.libraryOrder => '默认顺序',
    LibrarySort.name => '名称排序',
    LibrarySort.favoritesFirst => '收藏优先',
  };
}
