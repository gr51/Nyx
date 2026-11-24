// 构建故事、角色与我的底部导航，并保持系统安全区内的稳定布局。
import 'package:material_ui/material_ui.dart';

/// Quiet bottom navigation with a stable footprint above the system inset.
class NightNavigationBar extends StatelessWidget {
  const NightNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
  }) : assert(selectedIndex >= 0 && selectedIndex < 3);

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  static const _destinations = [
    (label: '故事', icon: Icons.auto_stories_outlined),
    (label: '角色', icon: Icons.people_outline_rounded),
    (label: '我的', icon: Icons.person_outline_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 240);

    return Material(
      color: colors.surfaceContainerLow,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          // Keep the navigation inset when the keyboard changes view padding.
          maintainBottomViewPadding: true,
          minimum: const EdgeInsets.only(bottom: 4),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                for (var index = 0; index < _destinations.length; index++)
                  Expanded(
                    child: _NightDestination(
                      label: _destinations[index].label,
                      icon: _destinations[index].icon,
                      selected: selectedIndex == index,
                      duration: duration,
                      onTap: () => onDestinationSelected(index),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NightDestination extends StatelessWidget {
  const _NightDestination({
    required this.label,
    required this.icon,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = selected ? colors.primary : colors.onSurfaceVariant;
    final labelStyle =
        theme.textTheme.labelMedium ??
        const TextStyle(fontSize: 13, height: 1.4);

    return Semantics(
      container: true,
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: '切换到$label',
        excludeFromSemantics: true,
        child: InkWell(
          onTap: onTap,
          excludeFromSemantics: true,
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 76),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: foreground, size: 24),
                  const SizedBox(height: 5),
                  AnimatedDefaultTextStyle(
                    style: labelStyle.copyWith(
                      color: foreground,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                    duration: duration,
                    curve: Curves.easeInOut,
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 6),
                  // The marker changes within a fixed slot, never the target.
                  SizedBox(
                    height: 3,
                    child: Center(
                      child: AnimatedContainer(
                        width: selected ? 20 : 8,
                        height: 2,
                        duration: duration,
                        curve: Curves.easeInOut,
                        decoration: BoxDecoration(
                          color: selected
                              ? colors.primary
                              : colors.primary.withValues(alpha: 0),
                          borderRadius: const BorderRadius.all(
                            Radius.circular(1),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
