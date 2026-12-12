// 组合角色搜索、筛选、加载提示与列表或空状态内容。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';

import 'library_character_tile.dart';
import 'library_empty_state.dart';
import 'library_filter_tabs.dart';
import 'library_organization_controls.dart';
import 'library_search_field.dart';

/// Displays the current search results or the library empty state.
class LibraryContent extends StatelessWidget {
  const LibraryContent({
    super.key,
    required this.viewModel,
    required this.onSelect,
    required this.onFavorite,
    required this.onEditTags,
    required this.onImport,
    this.onExport,
    this.onEditCharacter,
    this.onRemove,
    this.exportingId,
    this.loadStatus,
    this.testLoadFailed = false,
  });

  final LibraryViewModel viewModel;
  final ValueChanged<CharacterCard> onSelect;
  final ValueChanged<CharacterCard> onFavorite;
  final ValueChanged<CharacterCard> onEditTags;
  final VoidCallback onImport;
  final ValueChanged<CharacterCard>? onExport;
  final ValueChanged<CharacterCard>? onEditCharacter;
  final ValueChanged<CharacterCard>? onRemove;
  final String? exportingId;
  final Widget? loadStatus;
  final bool testLoadFailed;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final characters = viewModel.visibleCharacters.toList(growable: false);
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LibrarySearchField(
                  query: viewModel.query,
                  onQueryChanged: viewModel.updateQuery,
                ),
                const SizedBox(height: 12),
                LibraryOrganizationControls(
                  viewModel: viewModel,
                  scrollable: false,
                  leading: LibraryFilterTabs(
                    selected: viewModel.filter,
                    onChanged: viewModel.updateFilter,
                    scrollable: false,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (loadStatus case final status?) SliverToBoxAdapter(child: status),
        if (testLoadFailed)
          SliverToBoxAdapter(
            child: ListTile(
              title: Text(s.text('无法加载临时测试角色', 'Could not load temporary test characters')),
              subtitle: Text(
                s.text(
                  '检查测试目录中的角色卡与头像文件。',
                  'Check the character cards and portrait files in the test directory.',
                ),
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
          sliver: SliverToBoxAdapter(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  s.text(
                    '${characters.length} / ${viewModel.totalCount} 个角色',
                    '${characters.length} / ${viewModel.totalCount} characters',
                  ),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                if (viewModel.hasConstraints ||
                    viewModel.sort != LibrarySort.libraryOrder)
                  TextButton(
                    onPressed: viewModel.resetFilters,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: Text(s.text('重置筛选', 'Reset Filters')),
                  ),
              ],
            ),
          ),
        ),
        if (characters.isNotEmpty) ...[
          SliverLayoutBuilder(
            builder: (context, constraints) {
              Widget buildTile(BuildContext context, int index) {
                final card = characters[index];
                return LibraryCharacterTile(
                  key: ValueKey(card.id),
                  card: card,
                  onSelect: onSelect,
                  isFavorite: viewModel.organizationFor(card).isFavorite,
                  tags: viewModel.tagsFor(card),
                  onFavorite: viewModel.canOrganize(card)
                      ? () => onFavorite(card)
                      : null,
                  onEditTags: viewModel.canOrganize(card)
                      ? () => onEditTags(card)
                      : null,
                  onExport: card.source == TestCharacterSource.test
                      ? null
                      : onExport,
                  onEdit: card.source == TestCharacterSource.test ||
                          onEditCharacter == null
                      ? null
                      : () => onEditCharacter!(card),
                  onRemove: onRemove != null && viewModel.canRemove(card)
                      ? () => onRemove!(card)
                      : null,
                  chooseExportFormat: viewModel.canChooseExportFormat,
                  exportEnabled: exportingId == null && !viewModel.removalOpen,
                  exporting: exportingId == card.id,
                );
              }

              final width = constraints.crossAxisExtent;
              if (width >= 680) {
                final columns = width >= 1040 ? 3 : 2;
                return SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  sliver: SliverGrid.builder(
                    itemCount: characters.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      mainAxisExtent: 148,
                    ),
                    itemBuilder: buildTile,
                  ),
                );
              }
              return SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                sliver: SliverList.separated(
                  itemCount: characters.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: buildTile,
                ),
              );
            },
          ),
        ] else
          SliverLayoutBuilder(
            builder: (context, constraints) {
              final remainingHeight =
                  constraints.viewportMainAxisExtent -
                  constraints.precedingScrollExtent;

              // A minimum, not a fixed height: small screens, keyboards and
              // scaled text can scroll naturally.
              return SliverToBoxAdapter(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: remainingHeight > 0 ? remainingHeight : 0,
                  ),
                  child: Align(
                    alignment: const Alignment(0, -0.45),
                    child: LibraryEmptyState(
                      hasConstraints: viewModel.hasConstraints,
                      onImport: onImport,
                      onResetFilters: viewModel.resetFilters,
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
