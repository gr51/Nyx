// 提供极简克制的底部分页条：左右图标翻页与居中可点选页码，统一圆角细线质感。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';

class NyxPaginationBar extends StatelessWidget {
  const NyxPaginationBar({
    super.key,
    required this.currentPage,
    required this.totalPages,
    required this.onSelectPage,
    this.totalItems,
  });

  /// 从 0 开始的当前页索引。
  final int currentPage;
  final int totalPages;
  final ValueChanged<int> onSelectPage;
  final int? totalItems;

  Future<void> _pickPage(BuildContext context) async {
    final theme = Theme.of(context);
    final tokens = NyxSurfaceTokens.of(theme);
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      NyxStrings.tr(context, '跳转页码', 'Jump to page'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (totalItems != null)
                    Text(
                      NyxStrings.tr(
                        context,
                        '共 $totalItems 项',
                        '$totalItems items',
                      ),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < totalPages; i++)
                        _PageNumberCell(
                          number: i + 1,
                          selected: i == currentPage,
                          tokens: tokens,
                          style: theme.textTheme.labelLarge,
                          onTap: () => Navigator.of(context).pop(i),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && picked != currentPage) {
      onSelectPage(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = NyxSurfaceTokens.of(theme);
    final hasPrev = currentPage > 0;
    final hasNext = currentPage + 1 < totalPages;

    return Center(
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: tokens.border.withValues(alpha: 0.85),
            width: 0.75,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _NavButton(
                tooltip: NyxStrings.tr(context, '上一页', 'Previous page'),
                icon: Icons.chevron_left_rounded,
                enabled: hasPrev,
                tokens: tokens,
                onPressed: hasPrev ? () => onSelectPage(currentPage - 1) : null,
              ),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: totalPages > 1 ? () => _pickPage(context) : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      Text(
                        '${currentPage + 1}',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: tokens.text,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        '/ $totalPages',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: tokens.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _NavButton(
                tooltip: NyxStrings.tr(context, '下一页', 'Next page'),
                icon: Icons.chevron_right_rounded,
                enabled: hasNext,
                tokens: tokens,
                onPressed: hasNext ? () => onSelectPage(currentPage + 1) : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.tooltip,
    required this.icon,
    required this.enabled,
    required this.tokens,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool enabled;
  final NyxSurfaceTokens tokens;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    constraints: const BoxConstraints.tightFor(width: 36, height: 36),
    padding: EdgeInsets.zero,
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    icon: Icon(
      icon,
      size: 20,
      color: enabled ? tokens.text : tokens.muted.withValues(alpha: 0.35),
    ),
  );
}

class _PageNumberCell extends StatelessWidget {
  const _PageNumberCell({
    required this.number,
    required this.selected,
    required this.tokens,
    required this.style,
    required this.onTap,
  });

  final int number;
  final bool selected;
  final NyxSurfaceTokens tokens;
  final TextStyle? style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 48,
    height: 40,
    child: Material(
      color: selected ? tokens.accent : tokens.surfaceAlt,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Center(
          child: Text(
            '$number',
            style: style?.copyWith(
              color: selected ? tokens.accentText : tokens.text,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    ),
  );
}
