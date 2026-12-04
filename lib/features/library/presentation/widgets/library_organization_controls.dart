// 提供可换行或横向组合的收藏、来源、标签筛选与排序控件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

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
      PopupMenuButton<String>(
        tooltip: '筛选标签',
        initialValue: tag ?? '',
        position: PopupMenuPosition.under,
        onSelected: (value) =>
            viewModel.updateTag(value.isEmpty ? null : value),
        itemBuilder: (context) => [
          _menuItem(context, value: '', label: '全部标签', selected: tag == null),
          for (final value in tags)
            _menuItem(
              context,
              value: value,
              label: value,
              selected: tag == value,
            ),
        ],
        child: _MenuLabel(label: tag ?? '标签', active: tag != null),
      ),
      PopupMenuButton<String>(
        tooltip: '筛选来源',
        initialValue: viewModel.source?.name ?? '',
        position: PopupMenuPosition.under,
        onSelected: (value) => viewModel.updateSource(
          value.isEmpty ? null : TestCharacterSource.values.byName(value),
        ),
        itemBuilder: (context) => [
          _menuItem(
            context,
            value: '',
            label: '全部来源',
            selected: viewModel.source == null,
          ),
          for (final source in sources)
            _menuItem(
              context,
              value: source.name,
              label: _sourceLabel(source),
              selected: viewModel.source == source,
            ),
        ],
        child: _MenuLabel(
          label: _sourceLabel(viewModel.source),
          active: viewModel.source != null,
        ),
      ),
      PopupMenuButton<LibrarySort>(
        tooltip: '角色排序',
        initialValue: viewModel.sort,
        position: PopupMenuPosition.under,
        onSelected: viewModel.updateSort,
        itemBuilder: (context) => [
          for (final sort in LibrarySort.values)
            _menuItem(
              context,
              value: sort,
              label: _sortLabel(sort),
              selected: viewModel.sort == sort,
            ),
        ],
        child: _MenuLabel(
          label: _sortLabel(viewModel.sort),
          active: viewModel.sort != LibrarySort.libraryOrder,
        ),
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

  PopupMenuItem<T> _menuItem<T>(
    BuildContext context, {
    required T value,
    required String label,
    required bool selected,
  }) {
    final colors = Theme.of(context).colorScheme;
    return PopupMenuItem<T>(
      value: value,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (selected) ...[
            const SizedBox(width: 12),
            Icon(Icons.check_rounded, size: 17, color: colors.primary),
          ],
        ],
      ),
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
  const _MenuLabel({required this.label, this.active = false});
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40, maxWidth: 200),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: active ? colors.primaryContainer : colors.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? colors.primary.withValues(alpha: 0.4) : nyx.border,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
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
    );
  }
}
