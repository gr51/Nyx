// 展示真实已安装包列表与搜索空态，仅提供按版本卸载而不暴露启用或执行控件。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/plugin_package.dart';

class PluginRegistryList extends StatelessWidget {
  const PluginRegistryList({
    super.key,
    required this.hasQuery,
    required this.installations,
    required this.onRemove,
    this.busy = false,
  });
  final bool hasQuery;
  final List<PluginInstallation> installations;
  final ValueChanged<PluginInstallation> onRemove;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (busy)
          const Padding(
            padding: EdgeInsets.all(16),
            child: LinearProgressIndicator(),
          ),
        if (installations.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
              child: Text(
                hasQuery ? '未找到匹配插件' : '暂无插件',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        for (final installation in installations)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    installation.manifest.name,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${installation.manifest.id} · ${installation.manifest.version}',
                  ),
                  const SizedBox(height: 4),
                  Text('仅安装 · 未运行', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      onPressed: busy ? null : () => onRemove(installation),
                      child: const Text('卸载'),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
