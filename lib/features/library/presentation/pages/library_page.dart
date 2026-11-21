import 'package:material_ui/material_ui.dart';
import 'package:yetan/features/library/presentation/view_models/library_view_model.dart';
import 'package:yetan/features/library/presentation/widgets/import_preview_sheet.dart';
import 'package:yetan/features/library/presentation/widgets/library_empty_state.dart';

/// The characters tab. The app shell owns navigation and settings.
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.onImport,
    required this.onOpenSettings,
  });

  final VoidCallback onImport;
  final VoidCallback onOpenSettings;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _viewModel = LibraryViewModel();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void dispose() {
    _viewModel.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    _viewModel.clearQuery();
    _searchFocus.requestFocus();
  }

  void _showImportPreview() {
    _searchFocus.unfocus();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      barrierLabel: '关闭导入预览',
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (context) => const ImportPreviewSheet(),
    );
  }

  void _openSettings() {
    _searchFocus.unfocus();
    widget.onOpenSettings();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _viewModel,
      builder: (context, _) {
        return CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              sliver: SliverToBoxAdapter(child: _buildHeader(context)),
            ),
            SliverLayoutBuilder(
              builder: (context, constraints) {
                final remainingHeight =
                    constraints.viewportMainAxisExtent -
                    constraints.precedingScrollExtent;

                // Avoid intrinsic sizing: LibraryEmptyState uses a LayoutBuilder.
                // Natural height lets the page scroll with a keyboard or large text.
                return SliverToBoxAdapter(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: remainingHeight > 0 ? remainingHeight : 0,
                    ),
                    child: Center(
                      child: LibraryEmptyState(
                        onImport: widget.onImport,
                        query: _viewModel.query,
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  '角色',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.5,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: '导入角色卡（预览）',
              onPressed: _showImportPreview,
              icon: const Icon(Icons.file_upload_outlined),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: '设置',
              onPressed: _openSettings,
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _searchController,
          focusNode: _searchFocus,
          textInputAction: TextInputAction.search,
          onChanged: _viewModel.updateQuery,
          onSubmitted: (_) => _searchFocus.unfocus(),
          onTapOutside: (_) => _searchFocus.unfocus(),
          decoration: InputDecoration(
            hintText: '搜索角色',
            prefixIcon: const ExcludeSemantics(
              child: Icon(Icons.search_rounded),
            ),
            suffixIcon: _viewModel.query.isEmpty
                ? null
                : IconButton(
                    tooltip: '清空搜索',
                    onPressed: _clearSearch,
                    icon: const Icon(Icons.close_rounded),
                  ),
          ),
        ),
      ],
    );
  }
}
