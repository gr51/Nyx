// 以整宽分组卡片展示已安装扩展与易读的空搜索状态。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../domain/models/plugin_package.dart';

class PluginRegistryList extends StatelessWidget {
  const PluginRegistryList({
    super.key,
    required this.hasQuery,
    required this.installations,
    required this.onRemove,
    this.busy = false,
    this.overview,
  });

  final bool hasQuery;
  final List<PluginInstallation> installations;
  final ValueChanged<PluginInstallation> onRemove;
  final bool busy;
  final Widget? overview;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (busy)
          const Padding(
            padding: EdgeInsets.all(16),
            child: LinearProgressIndicator(),
          ),
        ?overview,
        if (overview != null) const SizedBox(height: 20),
        if (!hasQuery || installations.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              '已安装扩展',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: context.nyx.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: installations.isEmpty
              ? _PluginsEmptyRow(hasQuery: hasQuery)
              : Column(
                  children: [
                    for (final (index, installation)
                        in installations.indexed) ...[
                      if (index > 0) const Divider(height: 1, indent: 16),
                      _InstallationRow(
                        installation: installation,
                        onRemove: busy ? null : () => onRemove(installation),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _PluginsEmptyRow extends StatelessWidget {
  const _PluginsEmptyRow({required this.hasQuery});

  final bool hasQuery;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: nyx.surfaceAlt,
              shape: BoxShape.circle,
            ),
            child: Icon(
              hasQuery ? Icons.search_off_rounded : Icons.extension_outlined,
              size: 21,
              color: nyx.muted,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasQuery ? '未找到匹配插件' : '暂无插件',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  hasQuery
                      ? '试试更换插件名称或 ID 关键词'
                      : '可点击右上角安装 .tpg 插件扩展包',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: nyx.muted,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InstallationRow extends StatelessWidget {
  const _InstallationRow({required this.installation, required this.onRemove});

  final PluginInstallation installation;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  installation.manifest.name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: onRemove,
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('卸载'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              const _PluginDetailPill(label: '仅安装 · 未运行'),
              _PluginDetailPill(label: '版本 ${installation.manifest.version}'),
            ],
          ),
          if (installation.grantedCapabilities.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final capability in installation.grantedCapabilities)
                  _PluginDetailPill(label: capability.label, outlined: true),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Text(
            installation.manifest.id,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
          ),
        ],
      ),
    );
  }
}

class _PluginDetailPill extends StatelessWidget {
  const _PluginDetailPill({required this.label, this.outlined = false});

  final String label;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: outlined ? null : nyx.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: outlined ? Border.all(color: nyx.border) : null,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: nyx.muted,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
