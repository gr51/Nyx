import 'package:material_ui/material_ui.dart';

class LibraryEmptyState extends StatefulWidget {
  const LibraryEmptyState({super.key, required this.onImport, this.query = ''});

  final VoidCallback onImport;
  final String query;

  @override
  State<LibraryEmptyState> createState() => _LibraryEmptyStateState();
}

class _LibraryEmptyStateState extends State<LibraryEmptyState>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final Animation<double> _opacity = _entrance.drive(
    Tween<double>(
      begin: 0.72,
      end: 1,
    ).chain(CurveTween(curve: Curves.easeOutCubic)),
  );
  bool _hasEntered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);

    if (reduceMotion) {
      // Also finish an in-flight reveal if the system preference changes.
      _hasEntered = true;
      _entrance.value = 1;
    } else if (!_hasEntered) {
      _hasEntered = true;
      _entrance.forward();
    }
  }

  @override
  void dispose() {
    _entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasQuery = widget.query.trim().isNotEmpty;

    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontalPadding = constraints.maxWidth < 360 ? 20.0 : 28.0;

        return SingleChildScrollView(
          primary: false,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.hasBoundedHeight
                  ? constraints.maxHeight
                  : 0,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: 36,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 340),
                  child: FadeTransition(
                    opacity: _opacity,
                    alwaysIncludeSemantics: true,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ExcludeSemantics(
                          child: Container(
                            width: 76,
                            height: 76,
                            decoration: BoxDecoration(
                              color: hasQuery
                                  ? colors.surfaceContainerLow
                                  : colors.primaryContainer,
                              borderRadius: BorderRadius.circular(22),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              hasQuery
                                  ? Icons.search_off_rounded
                                  : Icons.badge_outlined,
                              size: 32,
                              color: hasQuery
                                  ? colors.onSurfaceVariant
                                  : colors.onPrimaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        Semantics(
                          header: true,
                          liveRegion: true,
                          child: Text(
                            hasQuery ? '没有找到相关角色' : '还没有角色',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              color: colors.onSurface,
                              fontWeight: FontWeight.w600,
                              height: 1.35,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          hasQuery
                              ? '试试其他关键词，或查看角色卡导入说明。'
                              : '角色会收藏在这里。\n导入尚未接入，可先查看导入说明。',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.65,
                          ),
                        ),
                        const SizedBox(height: 28),
                        Semantics(
                          hint: '打开导入预览，不会选择文件或创建角色',
                          child: FilledButton.icon(
                            onPressed: widget.onImport,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(176, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 14,
                              ),
                              visualDensity: VisualDensity.standard,
                              tapTargetSize: MaterialTapTargetSize.padded,
                            ),
                            icon: const Icon(
                              Icons.file_upload_outlined,
                              size: 20,
                            ),
                            label: const Text(
                              '导入角色卡',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
