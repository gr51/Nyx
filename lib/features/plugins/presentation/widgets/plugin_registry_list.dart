// 分组展示统一插件目录，提供来源标识、状态筛选、加载反馈与可恢复的空列表。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../domain/models/plugin_package.dart';
import '../view_models/plugins_view_model.dart';
import 'plugin_status_badge.dart';

class PluginRegistryFilters extends StatelessWidget {
  const PluginRegistryFilters({
    super.key,
    required this.filter,
    required this.onChanged,
    this.hasFailures = false,
  });

  final PluginRegistryFilter filter;
  final ValueChanged<PluginRegistryFilter> onChanged;
  final bool hasFailures;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final (value, label) in const [
        (PluginRegistryFilter.all, '全部'),
        (PluginRegistryFilter.enabled, '已启用'),
        (PluginRegistryFilter.disabled, '已停用'),
        (PluginRegistryFilter.installed, '已安装'),
        (PluginRegistryFilter.attention, '需处理'),
      ])
        if (value != PluginRegistryFilter.attention ||
            hasFailures ||
            filter == value)
          ChoiceChip(
            key: ValueKey('plugins-filter-${value.name}'),
            label: Text(label),
            avatar: value == PluginRegistryFilter.attention
                ? const Icon(Icons.error_outline_rounded, size: 18)
                : null,
            selected: filter == value,
            onSelected: (_) => onChanged(value),
          ),
    ],
  );
}

class PluginRegistryList extends StatelessWidget {
  const PluginRegistryList({
    super.key,
    required this.hasQuery,
    required this.entries,
    required this.onRemove,
    this.busy = false,
    this.filter = PluginRegistryFilter.all,
    this.loading = false,
    this.packageError,
    this.onReload,
    this.onClearFilters,
    this.onImport,
    required this.onToggle,
    required this.onPreview,
    required this.onInstall,
  });

  final bool hasQuery;
  final List<PluginRegistryEntry> entries;
  final ValueChanged<PluginRegistryEntry> onRemove;
  final bool busy;
  final PluginRegistryFilter filter;
  final bool loading;
  final String? packageError;
  final VoidCallback? onReload;
  final VoidCallback? onClearFilters;
  final VoidCallback? onImport;
  final void Function(PluginRegistryEntry entry, bool enabled)? onToggle;
  final VoidCallback? Function(PluginRegistryEntry entry)? onPreview;
  final void Function(PluginRegistryEntry entry)? onInstall;

  @override
  Widget build(BuildContext context) {
    final filtered = hasQuery || filter != PluginRegistryFilter.all;
    final noResults = entries.isEmpty && !loading && packageError == null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (busy && !loading)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: LinearProgressIndicator(semanticsLabel: '正在处理插件'),
          ),
        if (loading)
          const _RegistryStateCard(
            icon: Icons.inventory_2_outlined,
            title: '正在加载插件',
            loading: true,
          )
        else if (packageError != null)
          _RegistryStateCard(
            icon: Icons.error_outline_rounded,
            title: '未能加载插件',
            message: packageError,
            error: true,
            actionLabel: '重新加载',
            onAction: busy ? null : onReload,
          )
        else if (noResults)
          _RegistryStateCard(
            icon: Icons.search_off_rounded,
            title: filtered
                ? (hasQuery
                      ? '未找到匹配插件'
                      : switch (filter) {
                          PluginRegistryFilter.enabled => '没有已启用的插件',
                          PluginRegistryFilter.disabled => '没有已停用的插件',
                          PluginRegistryFilter.attention => '没有需要处理的插件',
                          _ => '暂无已安装插件',
                        })
                : '暂无已安装插件',
            actionLabel: filter == PluginRegistryFilter.installed && !hasQuery
                ? '安装插件包'
                : filtered
                ? '清除筛选'
                : '安装插件包',
            onAction: filter == PluginRegistryFilter.installed && !hasQuery
                ? (busy ? null : onImport)
                : filtered
                ? onClearFilters
                : (busy ? null : onImport),
          )
        else ...[
          Semantics(
            header: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: Text(
                '插件 · ${entries.length}',
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ),
          for (final entry in entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _PluginRegistryCard(
                key: ValueKey((entry.record.id, entry.record.digest)),
                entry: entry,
                busy: busy,
                onRemove: busy ? null : () => onRemove(entry),
                onToggle: entry.isAppProvided && entry.installed
                    ? (value) => onToggle?.call(entry, value)
                    : null,
                onPreview: entry.isAppProvided ? onPreview?.call(entry) : null,
                onInstall: entry.isAppProvided && !entry.installed
                    ? () => onInstall?.call(entry)
                    : null,
              ),
            ),
        ],
      ],
    );
  }
}

class _RegistryStateCard extends StatelessWidget {
  const _RegistryStateCard({
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.loading = false,
    this.error = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool loading;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: loading || error,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Icon(
                  icon,
                  color: error ? theme.colorScheme.error : context.nyx.muted,
                  size: 26,
                ),
              ),
              const SizedBox(height: 12),
              Text(title, style: theme.textTheme.titleSmall),
              if (message != null) ...[
                const SizedBox(height: 6),
                Text(message!, style: theme.textTheme.bodyMedium),
              ],
              if (loading) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
              ],
              if (actionLabel != null) ...[
                const SizedBox(height: 12),
                OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PluginRegistryCard extends StatelessWidget {
  const _PluginRegistryCard({
    super.key,
    required this.entry,
    required this.busy,
    required this.onRemove,
    required this.onToggle,
    required this.onPreview,
    required this.onInstall,
  });

  final PluginRegistryEntry entry;
  final bool busy;
  final VoidCallback? onRemove;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onPreview;
  final VoidCallback? onInstall;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final record = entry.record;
    final builtin = entry.isAppProvided;
    final summary = entry.summary;
    final capabilities =
        entry.installation?.grantedCapabilities
            .map((item) => item.label)
            .toList(growable: false) ??
        record.capabilityIds.toList(growable: false);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Icon(
                    builtin ? Icons.apps_outlined : Icons.inventory_2_outlined,
                    color: context.nyx.muted,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        record.name,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        record.id,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: context.nyx.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!builtin)
                  PopupMenuButton<String>(
                    tooltip: '管理${record.name}',
                    enabled: onRemove != null,
                    onSelected: (_) => onRemove?.call(),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'remove',
                        child: Row(
                          children: [
                            Icon(
                              Icons.delete_outline_rounded,
                              color: theme.colorScheme.error,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                '卸载插件',
                                style: TextStyle(
                                  color: theme.colorScheme.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (summary case final summary?) ...[
              Text(
                summary,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: context.nyx.muted,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PluginStatusBadge(
                  label: record.source.label,
                  icon: builtin
                      ? Icons.apps_outlined
                      : Icons.inventory_2_outlined,
                ),
                PluginStatusBadge(
                  label: !entry.installed
                      ? '未安装'
                      : entry.enabled
                      ? '已启用'
                      : '已停用',
                  icon: !entry.installed
                      ? Icons.download_outlined
                      : entry.enabled
                      ? Icons.check_circle_outline_rounded
                      : Icons.pause_circle_outline_rounded,
                  active: entry.installed && entry.enabled,
                ),
                Text(
                  'v${record.version}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.nyx.muted,
                  ),
                ),
              ],
            ),
            if (capabilities.isNotEmpty) ...[
              const SizedBox(height: 8),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                title: const Text('权限'),
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final capability in capabilities)
                          Chip(
                            label: Text(capability),
                            visualDensity: VisualDensity.compact,
                            side: BorderSide(color: context.nyx.border),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                if (onPreview != null)
                  TextButton(
                    onPressed: busy ? null : onPreview,
                    child: const Text('详情'),
                  ),
                if (builtin)
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : (entry.installed ? onRemove : onInstall),
                    icon: Icon(
                      entry.installed
                          ? Icons.delete_outline_rounded
                          : Icons.download_outlined,
                    ),
                    label: Text(entry.installed ? '卸载' : '重新安装'),
                  ),
                if (builtin && entry.installed)
                  Switch.adaptive(
                    value: entry.enabled,
                    onChanged: busy ? null : onToggle,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
