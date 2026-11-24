// 渲染工作室高级资产模块列表，并将导航交由应用提供的回调处理。
import 'package:material_ui/material_ui.dart';

import 'studio_module_tile.dart';

/// The studio's seven module links. The app owns all destination routing.
class StudioModuleNavigation extends StatelessWidget {
  const StudioModuleNavigation({super.key, required this.modules});

  final List<StudioModuleTile> modules;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Text('高级资产', style: theme.textTheme.titleSmall),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (index, module) in modules.indexed) ...[
                if (index > 0) const Divider(height: 1),
                ListTile(
                  key: ValueKey<String>(module.title),
                  title: Text(module.title),
                  subtitle: Text(module.subtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: module.onTap,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
