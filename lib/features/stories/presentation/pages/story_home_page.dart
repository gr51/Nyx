// 组装故事首页和开始对话的入口，由应用壳承接导航操作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/ambient_scene.dart';
import 'package:nyx/features/stories/presentation/widgets/story_empty_state.dart';

/// Story-first content for the host scaffold and its bottom navigation.
class StoryHomePage extends StatelessWidget {
  const StoryHomePage({
    super.key,
    required this.onBrowseCharacters,
    required this.onImportCharacter,
  });

  final VoidCallback onBrowseCharacters;
  final VoidCallback onImportCharacter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AmbientScene(
      child: SafeArea(
        // The host owns the navigation bar and its bottom system inset.
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontalPadding = constraints.maxWidth >= 600 ? 32.0 : 20.0;
            const bottomBreathingRoom = 40.0;

            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    horizontalPadding,
                    16,
                    horizontalPadding,
                    12,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Semantics(
                      header: true,
                      child: Text(
                        'Nyx',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.onSurface,
                          letterSpacing: 2,
                        ),
                      ),
                    ),
                  ),
                ),
                SliverLayoutBuilder(
                  builder: (context, sliverConstraints) {
                    final remainingHeight =
                        sliverConstraints.viewportMainAxisExtent -
                        sliverConstraints.precedingScrollExtent -
                        bottomBreathingRoom;

                    // A minimum, not a fixed height: scaled text can grow and
                    // scroll naturally without intrinsic layout or flex limits.
                    return SliverToBoxAdapter(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: remainingHeight > 0 ? remainingHeight : 0,
                        ),
                        child: Center(
                          // The empty state owns its padding and action layout.
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 480),
                            child: StoryEmptyState(
                              onBrowseCharacters: onBrowseCharacters,
                              onImportCharacter: onImportCharacter,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SliverToBoxAdapter(
                  child: SizedBox(height: bottomBreathingRoom),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
