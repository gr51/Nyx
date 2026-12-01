// 渲染工坊分组模块列表与行尾当前值，并将导航交由应用提供的回调处理。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import 'studio_module_tile.dart';

/// The studio's grouped module links. The app owns all destination routing.
class StudioModuleNavigation extends StatelessWidget {
  const StudioModuleNavigation({super.key, required this.modules});

  final List<StudioModuleTile> modules;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final groups = <({String title, List<StudioModuleTile> items})>[];
    for (final module in modules) {
      final heading = module.group ?? '高级资产';
      final last = groups.lastOrNull;
      if (last != null && last.title == heading) {
        last.items.add(module);
      } else {
        groups.add((title: heading, items: [module]));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (groupIndex, section) in groups.indexed) ...[
          if (groupIndex > 0) const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              section.title,
              style: theme.textTheme.labelLarge?.copyWith(
                color: nyx.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, module) in section.items.indexed) ...[
                  if (index > 0) const Divider(height: 1, indent: 52),
                  ListTile(
                    key: ValueKey<String>(module.title),
                    leading: module.icon != null
                        ? Icon(module.icon, size: 22, color: nyx.muted)
                        : null,
                    title: Text(module.title),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        if (module.value case final value?)
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 140),
                            child: Text(
                              value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: nyx.muted,
                              ),
                            ),
                          ),
                        Icon(Icons.chevron_right_rounded, color: nyx.muted),
                      ],
                    ),
                    onTap: module.onTap,
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}
