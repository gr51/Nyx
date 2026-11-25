// 提供可组合的收藏、来源、标签筛选与排序，在窄屏和大字号下自动换行。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/character_card.dart';
import '../view_models/library_view_model.dart';

class LibraryOrganizationControls extends StatelessWidget {
  const LibraryOrganizationControls({super.key, required this.viewModel});

  final LibraryViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final tag = viewModel.tag;
    final tags = {...viewModel.availableTags, ?tag};
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilterChip(
          avatar: const Icon(Icons.star_outline_rounded, size: 18),
          label: const Text('收藏'),
          selected: viewModel.favoritesOnly,
          onSelected: viewModel.updateFavoritesOnly,
        ),
        PopupMenuButton<String>(
          tooltip: '筛选标签',
          initialValue: tag ?? '',
          onSelected: (value) =>
              viewModel.updateTag(value.isEmpty ? null : value),
          itemBuilder: (context) => [
            const PopupMenuItem(value: '', child: Text('全部标签')),
            for (final value in tags)
              PopupMenuItem(value: value, child: Text(value)),
          ],
          child: _MenuLabel(label: tag ?? '标签'),
        ),
        PopupMenuButton<String>(
          tooltip: '筛选来源',
          initialValue: viewModel.source?.name ?? '',
          onSelected: (value) => viewModel.updateSource(
            value.isEmpty ? null : TestCharacterSource.values.byName(value),
          ),
          itemBuilder: (context) => [
            const PopupMenuItem(value: '', child: Text('全部来源')),
            for (final source in TestCharacterSource.values)
              PopupMenuItem(
                value: source.name,
                child: Text(_sourceLabel(source)),
              ),
          ],
          child: _MenuLabel(label: _sourceLabel(viewModel.source)),
        ),
        PopupMenuButton<LibrarySort>(
          tooltip: '角色排序',
          initialValue: viewModel.sort,
          onSelected: viewModel.updateSort,
          itemBuilder: (context) => [
            for (final sort in LibrarySort.values)
              PopupMenuItem(value: sort, child: Text(_sortLabel(sort))),
          ],
          child: _MenuLabel(label: _sortLabel(viewModel.sort)),
        ),
      ],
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

class _MenuLabel extends StatelessWidget {
  const _MenuLabel({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48, maxWidth: 200),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const Icon(Icons.arrow_drop_down, size: 20),
        ],
      ),
    ),
  );
}
