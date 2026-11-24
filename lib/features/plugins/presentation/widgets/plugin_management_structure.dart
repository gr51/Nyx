// 说明尚未接入的插件挂载、设置与生命周期管理结构，不执行插件操作。
import 'package:material_ui/material_ui.dart';

/// Dormant schema for future plugin management. These labels describe planned
/// ownership only: no plugin, switch, setting, or lifecycle action is rendered.
class PluginManagementStructure extends StatelessWidget {
  const PluginManagementStructure({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('管理结构（未接入）', style: theme.textTheme.titleSmall),
            const SizedBox(height: 9),
            _structureRow('挂载位置', '消息区 · 顶栏 · 输入栏', muted),
            const SizedBox(height: 9),
            _structureRow('插件设置', 'AI 回复使用记忆 · 避免重复缓存匹配', muted),
            const SizedBox(height: 9),
            _structureRow('生命周期', '安装 / 卸载 / 启用由后续层接管', muted),
            const SizedBox(height: 9),
            Text(
              '当前不显示已安装插件，也不会执行任何插件操作。',
              style: theme.textTheme.labelSmall?.copyWith(color: muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _structureRow(String label, String value, Color muted) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: muted)),
        const SizedBox(height: 2),
        Text(value, style: TextStyle(fontSize: 11, color: muted)),
      ],
    );
  }
}
