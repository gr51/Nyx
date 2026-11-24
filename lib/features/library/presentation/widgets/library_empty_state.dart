// 展示角色库为空或筛选无结果时的说明，并提供角色导入入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';

/// Describes an empty library or a search with no matches.
class LibraryEmptyState extends StatelessWidget {
  const LibraryEmptyState({
    super.key,
    required this.onImport,
    this.query = '',
    this.filter = LibraryFilter.all,
  });

  final VoidCallback onImport;
  final String query;
  final LibraryFilter filter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasQuery = query.trim().isNotEmpty;
    final hasConstraints = hasQuery || filter != LibraryFilter.all;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 56),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasConstraints) ...[
                ExcludeSemantics(
                  child: Icon(
                    Icons.search_off_rounded,
                    size: 32,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
              ],
              Semantics(
                header: true,
                liveRegion: true,
                child: Text(
                  hasConstraints ? '没有找到符合条件的角色' : '还没有角色',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                hasConstraints ? '试试调整关键词或筛选条件。' : '角色会收藏在这里。\n还可以从文件导入角色卡。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.65,
                ),
              ),
              const SizedBox(height: 28),
              FilledButton.icon(
                onPressed: onImport,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(176, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  visualDensity: VisualDensity.standard,
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                icon: const Icon(Icons.file_upload_outlined, size: 20),
                label: const Text('导入角色卡', textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
