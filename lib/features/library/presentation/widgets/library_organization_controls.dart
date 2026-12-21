// 提供可换行或横向组合的标签、来源与排序现代底部抽屉选择器。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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
    final s = NyxStrings.of(context);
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
        title: s.text('筛选标签', 'Filter by Tag'),
        label: tag ?? s.text('标签', 'Tags'),
        selected: tag ?? '',
        active: tag != null,
        leadingIcon: NyxIcons.tag,
        options: [
          NyxSelectOption(value: '', label: s.text('全部标签', 'All Tags')),
          for (final value in tags) NyxSelectOption(value: value, label: value),
        ],
        onChanged: (value) => viewModel.updateTag(value.isEmpty ? null : value),
      ),
      NyxSelectPill<String>(
        title: s.text('筛选来源', 'Filter by Source'),
        label: _sourceLabel(s, viewModel.source),
        selected: viewModel.source?.name ?? '',
        active: viewModel.source != null,
        leadingIcon: Icons.layers_outlined,
        options: [
          NyxSelectOption(value: '', label: s.text('全部来源', 'All Sources')),
          for (final source in sources)
            NyxSelectOption(
              value: source.name,
              label: _sourceLabel(s, source),
            ),
        ],
        onChanged: (value) => viewModel.updateSource(
          value.isEmpty ? null : TestCharacterSource.values.byName(value),
        ),
      ),
      NyxSelectPill<LibrarySort>(
        title: s.text('角色排序', 'Sort Characters'),
        label: _sortPillLabel(s, viewModel.sort),
        selected: viewModel.sort,
        active: viewModel.sort != LibrarySort.libraryOrder,
        leadingIcon: NyxIcons.sort,
        options: [
          for (final sort in LibrarySort.values)
            NyxSelectOption(value: sort, label: _sortLabel(s, sort)),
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
              spacing: 6,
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

  String _sourceLabel(NyxStrings s, TestCharacterSource? source) =>
      switch (source) {
        null => s.text('来源', 'Source'),
        TestCharacterSource.builtIn => s.text('内置', 'Built-in'),
        TestCharacterSource.imported => s.text('已导入', 'Imported'),
        TestCharacterSource.test => s.text('测试', 'Test'),
      };

  String _sortPillLabel(NyxStrings s, LibrarySort sort) => switch (sort) {
    LibrarySort.libraryOrder => s.text('排序', 'Sort'),
    LibrarySort.name => s.text('名称', 'Name'),
    LibrarySort.favoritesFirst => s.text('收藏', 'Favorites'),
  };

  String _sortLabel(NyxStrings s, LibrarySort sort) => switch (sort) {
    LibrarySort.libraryOrder => s.text('默认顺序', 'Default Order'),
    LibrarySort.name => s.text('名称排序', 'By Name'),
    LibrarySort.favoritesFirst => s.text('收藏优先', 'Favorites First'),
  };
}
