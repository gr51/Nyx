// 提供随窗口宽度切换侧栏与底部导航的自适应应用外壳。
import 'package:material_ui/material_ui.dart';

/// Shared navigation chrome. The child owns its page title and content.
class AdaptiveShell extends StatelessWidget {
  const AdaptiveShell({
    super.key,
    required this.child,
    required this.selectedIndex,
    required this.onDestinationSelected,
  }) : assert(selectedIndex >= 0 && selectedIndex < 2);

  final Widget child;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final useRail = constraints.maxWidth >= 840;

        return Scaffold(
          backgroundColor: colors.surface,
          body: SafeArea(
            // NavigationBar handles the bottom inset on compact layouts.
            bottom: useRail,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (useRail) ...[
                  FocusTraversalGroup(child: _buildRail(theme)),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: colors.outlineVariant,
                  ),
                ],
                Expanded(child: child),
              ],
            ),
          ),
          bottomNavigationBar: useRail
              ? null
              : FocusTraversalGroup(child: _buildBottomBar(theme)),
        );
      },
    );
  }

  Widget _buildRail(ThemeData theme) {
    final colors = theme.colorScheme;

    return NavigationRail(
      extended: true,
      minExtendedWidth: 208,
      backgroundColor: colors.surfaceContainerLow,
      labelType: NavigationRailLabelType.none,
      groupAlignment: -1,
      // Keep navigation reachable even in a short desktop window.
      scrollable: true,
      leadingAtTop: false,
      leading: SizedBox(
        width: 208,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(28, 24, 24, 24),
          child: Semantics(
            header: true,
            child: Text(
              'Nyx',
              style: theme.textTheme.titleLarge?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
      useIndicator: true,
      indicatorColor: colors.secondaryContainer,
      selectedIconTheme: IconThemeData(color: colors.onSecondaryContainer),
      unselectedIconTheme: IconThemeData(color: colors.onSurfaceVariant),
      selectedLabelTextStyle: theme.textTheme.labelLarge?.copyWith(
        color: colors.onSurface,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: theme.textTheme.labelLarge?.copyWith(
        color: colors.onSurfaceVariant,
      ),
      selectedIndex: selectedIndex,
      onDestinationSelected: onDestinationSelected,
      destinations: const [
        NavigationRailDestination(
          icon: Icon(Icons.people_outline),
          label: Text('角色'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.chat_bubble_outline),
          label: Text('故事'),
        ),
      ],
    );
  }

  Widget _buildBottomBar(ThemeData theme) {
    final colors = theme.colorScheme;

    return NavigationBar(
      backgroundColor: colors.surfaceContainerLow,
      elevation: 0,
      indicatorColor: colors.secondaryContainer,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith<TextStyle?>((states) {
        final selected = states.contains(WidgetState.selected);
        return theme.textTheme.labelMedium?.copyWith(
          color: selected ? colors.onSurface : colors.onSurfaceVariant,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        );
      }),
      maintainBottomViewPadding: true,
      selectedIndex: selectedIndex,
      onDestinationSelected: onDestinationSelected,
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.people_outline),
          label: '角色',
          tooltip: '角色',
        ),
        NavigationDestination(
          icon: Icon(Icons.chat_bubble_outline),
          label: '故事',
          tooltip: '故事',
        ),
      ],
    );
  }
}
