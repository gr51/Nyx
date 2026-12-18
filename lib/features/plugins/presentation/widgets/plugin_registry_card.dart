// 插件列表卡片与插件详情弹窗。
part of 'plugin_registry_list.dart';

class _PluginRegistryCard extends StatelessWidget {
  const _PluginRegistryCard({
    super.key,
    required this.entry,
    required this.entryBusy,
    required this.entryFailed,
    required this.globalBusy,
    required this.onTap,
    required this.onRemove,
    required this.onToggle,
    required this.onInstall,
    required this.onRetry,
  });

  final PluginRegistryEntry entry;
  final bool entryBusy;
  final bool entryFailed;
  final bool globalBusy;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onInstall;
  final VoidCallback? onRetry;

  Future<void> _showActionsSheet(BuildContext context) async {
    final theme = Theme.of(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final s = NyxStrings.of(sheetContext);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: Text(s.text('详情与权限', 'Details & Permissions')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    onTap?.call();
                  },
                ),
                if (entryFailed && onRetry != null)
                  ListTile(
                    leading: Icon(
                      Icons.refresh_rounded,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(
                      s.text('重试上次操作', 'Retry Last Action'),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      onRetry!();
                    },
                  ),
                if (entry.isAppProvided && entry.installed && onToggle != null)
                  ListTile(
                    leading: Icon(
                      entry.enabled
                          ? Icons.pause_circle_outline_rounded
                          : Icons.play_circle_outline_rounded,
                    ),
                    title: Text(
                      entry.enabled
                          ? s.text('停用插件', 'Disable Plugin')
                          : s.text('启用插件', 'Enable Plugin'),
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      onToggle!(!entry.enabled);
                    },
                  ),
                if (entry.isAppProvided && !entry.installed && onInstall != null)
                  ListTile(
                    leading: const Icon(Icons.download_rounded),
                    title: Text(s.text('安装插件', 'Install Plugin')),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      onInstall!();
                    },
                  ),
                if (entry.installed && onRemove != null) ...[
                  const Divider(height: 1),
                  ListTile(
                    leading: Icon(
                      Icons.delete_outline_rounded,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(
                      s.text('卸载', 'Uninstall'),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      onRemove!();
                    },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    final record = entry.record;
    final summary = entry.summary?.trim();
    final capabilities = _resolveCapabilityLabels(entry);
    final metaParts = <String>[
      entry.isAppProvided
          ? s.text('内置', 'Built-in')
          : s.text('外部', 'External'),
      'v${record.version}',
      if (capabilities.isNotEmpty)
        s.text('${capabilities.length} 项权限', '${capabilities.length} perms'),
    ];

    final nyx = context.nyx;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: nyx.border.withValues(alpha: 0.72),
          width: 0.75,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ExcludeSemantics(child: _PluginIconAvatar(entry: entry)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            record.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (entryFailed) ...[
                          const SizedBox(width: 6),
                          PluginStatusBadge(
                            label: s.text('保存失败', 'Save Failed'),
                            icon: Icons.error_outline_rounded,
                            error: true,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      (summary != null && summary.isNotEmpty)
                          ? summary
                          : (entry.isAppProvided
                              ? s.text('随应用提供的扩展插件', 'Built-in extension plugin')
                              : s.text('本地导入的扩展插件', 'Locally imported plugin')),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: context.nyx.muted,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      metaParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: context.nyx.muted.withValues(alpha: 0.85),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (entryBusy)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (entryFailed && onRetry != null)
                TextButton(
                  onPressed: onRetry,
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: Text(s.retry),
                )
              else if (!entry.installed && entry.isAppProvided)
                FilledButton.tonal(
                  onPressed: onInstall,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(s.text('安装', 'Install')),
                )
              else if (onToggle != null)
                Semantics(
                  label: s.text('${record.name} 开关', 'Toggle ${record.name}'),
                  toggled: entry.enabled,
                  child: Switch.adaptive(
                    value: entry.enabled,
                    onChanged: (value) {
                      HapticFeedback.selectionClick();
                      onToggle!(value);
                    },
                  ),
                ),
              IconButton(
                key: ValueKey('plugin-menu-${record.id}'),
                tooltip: s.text('更多操作', 'More Actions'),
                onPressed: globalBusy || entryBusy
                    ? null
                    : () => _showActionsSheet(context),
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 20,
                  color: context.nyx.muted,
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

/// 展示单个插件的完整说明、中文权限清单、技术元数据与启停/安装/卸载操作。
Future<void> showPluginDetailSheet(
  BuildContext context, {
  required PluginRegistryEntry entry,
  required bool busy,
  required bool failed,
  ValueChanged<bool>? onToggle,
  VoidCallback? onInstall,
  VoidCallback? onRemove,
  VoidCallback? onRetry,
}) {
  final theme = Theme.of(context);
  final s = NyxStrings.of(context);
  final record = entry.record;
  final summary = entry.summary?.trim();
  final capabilities = _resolveCapabilityLabels(entry);
  final statusLabel = failed
      ? s.text('需处理', 'Attention')
      : !entry.installed
      ? s.text('未安装', 'Not Installed')
      : entry.enabled
      ? s.text('已启用', 'Enabled')
      : s.text('已停用', 'Disabled');

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.78,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _PluginIconAvatar(entry: entry, size: 54, iconSize: 28),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          record.name,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            PluginStatusBadge(
                              label: entry.isAppProvided
                                  ? s.text('随应用提供', 'Built-in')
                                  : s.text('本地导入', 'Imported'),
                              icon: entry.isAppProvided
                                  ? Icons.verified_outlined
                                  : Icons.inventory_2_outlined,
                            ),
                            PluginStatusBadge(
                              label: statusLabel,
                              icon: failed
                                  ? Icons.error_outline_rounded
                                  : !entry.installed
                                  ? Icons.download_outlined
                                  : entry.enabled
                                  ? Icons.check_circle_outline_rounded
                                  : Icons.pause_circle_outline_rounded,
                              active: !failed && entry.installed && entry.enabled,
                              error: failed,
                            ),
                            PluginStatusBadge(
                              label: 'v${record.version}',
                              icon: Icons.tag_rounded,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (failed && onRetry != null) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.errorContainer.withValues(
                      alpha: 0.55,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 18,
                        color: theme.colorScheme.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.text('上次状态变更保存失败，请重试。', 'Failed to save last state change. Please retry.'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () {
                                Navigator.pop(sheetContext);
                                onRetry();
                              },
                        child: Text(s.retry),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Text(
                s.text('简介', 'Overview'),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: context.nyx.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                (summary != null && summary.isNotEmpty)
                    ? summary
                    : s.text('该插件未提供额外简介说明。', 'No additional overview provided by this plugin.'),
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
              ),
              if (capabilities.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                  s.text('权限清单（${capabilities.length}）', 'Permissions (${capabilities.length})'),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: context.nyx.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final label in capabilities)
                      Chip(
                        label: Text(label),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.45,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.text('插件标识：${record.id}', 'Plugin ID: ${record.id}'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: context.nyx.muted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      s.text('版本：v${record.version}', 'Version: v${record.version}'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: context.nyx.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  if (entry.installed && onRemove != null)
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: busy
                            ? null
                            : () {
                                Navigator.pop(sheetContext);
                                onRemove();
                              },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: theme.colorScheme.error,
                          side: BorderSide(
                            color: theme.colorScheme.error.withValues(
                              alpha: 0.45,
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.delete_outline_rounded, size: 18),
                        label: Text(s.text('卸载', 'Uninstall')),
                      ),
                    ),
                  if (entry.installed &&
                      onRemove != null &&
                      entry.isAppProvided &&
                      onToggle != null)
                    const SizedBox(width: 10),
                  if (entry.isAppProvided && entry.installed && onToggle != null)
                    Expanded(
                      child: FilledButton(
                        onPressed: busy
                            ? null
                            : () {
                                Navigator.pop(sheetContext);
                                onToggle(!entry.enabled);
                              },
                        child: Text(
                          entry.enabled
                              ? s.text('停用', 'Disable')
                              : s.text('启用', 'Enable'),
                        ),
                      ),
                    )
                  else if (entry.isAppProvided &&
                      !entry.installed &&
                      onInstall != null)
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () {
                                Navigator.pop(sheetContext);
                                onInstall();
                              },
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text(s.text('安装', 'Install')),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
