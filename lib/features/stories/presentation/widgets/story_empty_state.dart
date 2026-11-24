// 展示故事列表为空时的角色浏览和导入入口，并尊重减少动画设置。
import 'package:material_ui/material_ui.dart';

/// A quiet invitation to begin a story. The caller owns both actions.
class StoryEmptyState extends StatefulWidget {
  const StoryEmptyState({
    super.key,
    required this.onBrowseCharacters,
    required this.onImportCharacter,
  });

  final VoidCallback onBrowseCharacters;
  final VoidCallback onImportCharacter;

  @override
  State<StoryEmptyState> createState() => _StoryEmptyStateState();
}

class _StoryEmptyStateState extends State<StoryEmptyState>
    with SingleTickerProviderStateMixin {
  late final AnimationController _intro;
  late final Animation<double> _reveal;
  bool _hasIntroduced = false;

  @override
  void initState() {
    super.initState();
    _intro = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    _reveal = _intro.drive(CurveTween(curve: Curves.easeOutCubic));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      // Also finish immediately if the preference changes during the entrance.
      _hasIntroduced = true;
      _intro.value = 1;
    } else if (!_hasIntroduced) {
      _hasIntroduced = true;
      _intro.forward();
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final actionStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      ),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.padded,
      animationDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 140),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontalPadding = constraints.maxWidth < 360 ? 20.0 : 28.0;

        return SingleChildScrollView(
          primary: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.hasBoundedHeight
                  ? constraints.maxHeight
                  : 0,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: 32,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: AnimatedBuilder(
                    animation: _reveal,
                    // Keep layout and semantics stable throughout the entrance.
                    builder: (context, child) => Transform.translate(
                      offset: Offset(0, 8 * (1 - _reveal.value)),
                      child: Opacity(
                        opacity: 0.85 + 0.15 * _reveal.value,
                        child: child,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ExcludeSemantics(child: _StoryPrelude(colors: colors)),
                        const SizedBox(height: 24),
                        Text(
                          '故事，尚待开篇',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            letterSpacing: 1,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Semantics(
                          header: true,
                          child: Text(
                            '从一次相遇\n开始你的故事',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.displaySmall?.copyWith(
                              color: colors.onSurface,
                              fontWeight: FontWeight.w600,
                              height: 1.3,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '先去角色库看看，或带来自己的角色卡。',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.7,
                          ),
                        ),
                        const SizedBox(height: 28),
                        FocusTraversalGroup(
                          child: Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 12,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: widget.onBrowseCharacters,
                                style: actionStyle,
                                icon: const Icon(
                                  Icons.people_outline,
                                  size: 20,
                                ),
                                label: const Text(
                                  '浏览角色',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              TextButton.icon(
                                onPressed: widget.onImportCharacter,
                                style: actionStyle.copyWith(
                                  foregroundColor: WidgetStatePropertyAll(
                                    colors.onSurfaceVariant,
                                  ),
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
                            ],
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

/// A pair of unwritten pages, not a preview of existing content.
class _StoryPrelude extends StatelessWidget {
  const _StoryPrelude({required this.colors});

  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 104,
      height: 88,
      child: Stack(
        children: [
          Positioned(
            left: 17,
            top: 14,
            width: 54,
            height: 66,
            child: Transform.rotate(
              angle: -0.12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  border: Border.all(color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
          Positioned(
            left: 35,
            top: 6,
            width: 54,
            height: 70,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                border: Border.all(color: colors.outlineVariant),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 22,
                      color: colors.onPrimaryContainer,
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: 24,
                      height: 2,
                      color: colors.onPrimaryContainer.withValues(alpha: 0.4),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      width: 14,
                      height: 2,
                      color: colors.onPrimaryContainer.withValues(alpha: 0.4),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
