// 分组展示统一插件目录，提供紧凑单行卡片、底部操作单与详情弹层。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_skeleton.dart';

import '../../domain/models/plugin_capability.dart';
import '../../domain/models/plugin_package.dart';
import '../view_models/plugins_view_model.dart';
import 'plugin_status_badge.dart';

part 'plugin_registry_card.dart';

final Map<String, String> _capabilityLabels = {
  for (final cap in PluginCapability.values) cap.id: cap.label,
};

List<String> _resolveCapabilityLabels(PluginRegistryEntry entry) {
  final granted = entry.installation?.grantedCapabilities;
  if (granted != null) {
    return granted.map((item) => item.label).toList(growable: false);
  }
  return entry.record.capabilityIds
      .map((id) => _capabilityLabels[id] ?? id)
      .toList(growable: false);
}

/// 根据插件声明的能力与插槽选择图标，不按插件 ID 硬编码业务名称。
IconData pluginCapabilityGlyph({
  Iterable<String> capabilityIds = const [],
  Iterable<String> slots = const [],
  bool isAppProvided = false,
}) {
  final slotSet = slots.toSet();
  if (slotSet.contains('chatStatusHud') || slotSet.contains('chatOverlay')) {
    return Icons.dashboard_customize_rounded;
  }
  final caps = capabilityIds.toSet();
  if (caps.contains(PluginCapability.commandsRegister.id) ||
      (caps.contains(PluginCapability.chatGenerate.id) &&
          caps.contains(PluginCapability.eventsSubscribe.id))) {
    return Icons.auto_awesome_rounded;
  }
  if (caps.contains(PluginCapability.resourcesWrite.id) ||
      caps.contains(PluginCapability.chatWrite.id) ||
      caps.contains(PluginCapability.chatGenerate.id)) {
    return Icons.extension_rounded;
  }
  if (caps.contains(PluginCapability.tablesWrite.id) ||
      caps.contains(PluginCapability.tablesRead.id) ||
      caps.contains(PluginCapability.variablesWrite.id)) {
    return Icons.tune_rounded;
  }
  if (caps.contains(PluginCapability.promptWrite.id) ||
      caps.contains(PluginCapability.promptRead.id)) {
    return Icons.psychology_outlined;
  }
  if (caps.contains(PluginCapability.uiRender.id) &&
      caps.contains(PluginCapability.chatRead.id)) {
    return Icons.text_fields_rounded;
  }
  return isAppProvided ? Icons.widgets_outlined : Icons.extension_outlined;
}

Iterable<String> _manifestSlots(Map<String, Object?>? contributions) {
  final raw = contributions?['slots'];
  if (raw is! List) return const [];
  return raw.whereType<String>();
}

IconData _pluginGlyph(PluginRegistryEntry entry) => pluginCapabilityGlyph(
  capabilityIds: entry.record.capabilityIds,
  slots: _manifestSlots(entry.installation?.manifest.contributions),
  isAppProvided: entry.isAppProvided,
);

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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: 8,
        children: [
          for (final (value, label) in [
            (PluginRegistryFilter.all, s.text('全部', 'All')),
            (PluginRegistryFilter.enabled, s.text('已启用', 'Enabled')),
            (PluginRegistryFilter.disabled, s.text('已停用', 'Disabled')),
            (PluginRegistryFilter.installed, s.text('已安装', 'Installed')),
            (PluginRegistryFilter.attention, s.text('需处理', 'Attention')),
          ])
            if (value != PluginRegistryFilter.attention ||
                hasFailures ||
                filter == value)
              _PluginFilterPill(
                key: ValueKey('plugins-filter-${value.name}'),
                label: label,
                icon: value == PluginRegistryFilter.attention
                    ? Icons.error_outline_rounded
                    : null,
                selected: filter == value,
                accent: nyx.accent,
                accentText: nyx.accentText,
                surface: nyx.surface,
                text: nyx.muted,
                border: nyx.border,
                style: theme.textTheme.labelMedium,
                onTap: () => onChanged(value),
              ),
        ],
      ),
    );
  }
}

class _PluginFilterPill extends StatelessWidget {
  const _PluginFilterPill({
    super.key,
    required this.label,
    required this.selected,
    required this.accent,
    required this.accentText,
    required this.surface,
    required this.text,
    required this.border,
    required this.style,
    required this.onTap,
    this.icon,
  });

  final String label;
  final IconData? icon;
  final bool selected;
  final Color accent;
  final Color accentText;
  final Color surface;
  final Color text;
  final Color border;
  final TextStyle? style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: label,
    child: Material(
      color: selected ? accent : surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected ? accent : border.withValues(alpha: 0.85),
          width: 0.75,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              if (icon case final glyph?)
                Icon(glyph, size: 15, color: selected ? accentText : text),
              Text(
                label,
                style: style?.copyWith(
                  color: selected ? accentText : text,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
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
    required this.onInstall,
    this.isEntryBusy,
    this.isEntryFailed,
    this.onRetryEntry,
    this.onOpenDetail,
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
  final void Function(PluginRegistryEntry entry)? onInstall;
  final bool Function(PluginRegistryEntry entry)? isEntryBusy;
  final bool Function(PluginRegistryEntry entry)? isEntryFailed;
  final ValueChanged<PluginRegistryEntry>? onRetryEntry;
  final ValueChanged<PluginRegistryEntry>? onOpenDetail;

  Widget _buildCard(BuildContext context, PluginRegistryEntry entry) {
    final entryBusy = isEntryBusy?.call(entry) ?? false;
    final entryFailed = isEntryFailed?.call(entry) ?? false;
    final disabled = busy || entryBusy;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _PluginRegistryCard(
        key: ValueKey((entry.record.id, entry.record.digest)),
        entry: entry,
        entryBusy: entryBusy,
        entryFailed: entryFailed,
        globalBusy: busy,
        onTap: onOpenDetail == null ? null : () => onOpenDetail!(entry),
        onRemove: disabled || !entry.installed ? null : () => onRemove(entry),
        onToggle: !disabled && entry.isAppProvided && entry.installed
            ? (value) => onToggle?.call(entry, value)
            : null,
        onInstall: !disabled && entry.isAppProvided && !entry.installed
            ? () => onInstall?.call(entry)
            : null,
        onRetry: !disabled && entryFailed && onRetryEntry != null
            ? () => onRetryEntry!(entry)
            : null,
      ),
    );
  }

  List<Widget> _buildSections(BuildContext context) {
    final s = NyxStrings.of(context);
    final filtered = hasQuery || filter != PluginRegistryFilter.all;
    if (filtered) {
      final header = hasQuery
          ? s.text('匹配结果 · ${entries.length}', 'Matches · ${entries.length}')
          : '${switch (filter) {
              PluginRegistryFilter.enabled => s.text('已启用', 'Enabled'),
              PluginRegistryFilter.disabled => s.text('已停用', 'Disabled'),
              PluginRegistryFilter.installed => s.text('已安装', 'Installed'),
              PluginRegistryFilter.attention => s.text('需处理', 'Attention'),
              PluginRegistryFilter.all => s.text('插件', 'Plugins'),
            }} · ${entries.length}';
      return [
        _SectionHeader(title: header),
        for (final entry in entries) _buildCard(context, entry),
      ];
    }

    final enabled = <PluginRegistryEntry>[];
    final disabled = <PluginRegistryEntry>[];
    final available = <PluginRegistryEntry>[];
    for (final entry in entries) {
      if (!entry.installed) {
        available.add(entry);
      } else if (entry.enabled) {
        enabled.add(entry);
      } else {
        disabled.add(entry);
      }
    }

    final children = <Widget>[];
    void addGroup(String label, List<PluginRegistryEntry> items) {
      if (items.isEmpty) return;
      if (children.isNotEmpty) children.add(const SizedBox(height: 10));
      children.add(_SectionHeader(title: '$label · ${items.length}'));
      for (final entry in items) {
        children.add(_buildCard(context, entry));
      }
    }

    addGroup(s.text('已启用', 'Enabled'), enabled);
    addGroup(s.text('已停用', 'Disabled'), disabled);
    addGroup(s.text('可安装', 'Available'), available);
    return children;
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final filtered = hasQuery || filter != PluginRegistryFilter.all;
    final noResults = entries.isEmpty && !loading && packageError == null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (busy && !loading)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: LinearProgressIndicator(
              semanticsLabel: s.text('正在处理插件', 'Processing plugins'),
            ),
          ),
        if (loading)
          Semantics(
            label: s.text('正在加载插件', 'Loading plugins'),
            child: const NyxListSkeleton(
              itemCount: 5,
              showLeadingAvatar: true,
              padding: EdgeInsets.only(top: 4),
            ),
          )
        else if (packageError != null)
          _RegistryStateCard(
            icon: Icons.error_outline_rounded,
            title: s.text('未能加载插件', 'Failed to Load Plugins'),
            message: packageError,
            error: true,
            actionLabel: s.text('重新加载', 'Reload'),
            onAction: busy ? null : onReload,
          )
        else if (noResults)
          _RegistryStateCard(
            icon: filtered
                ? Icons.search_off_rounded
                : Icons.extension_off_outlined,
            title: filtered
                ? (hasQuery
                      ? s.text('未找到匹配插件', 'No matching plugins found')
                      : switch (filter) {
                          PluginRegistryFilter.enabled =>
                            s.text('没有已启用的插件', 'No enabled plugins'),
                          PluginRegistryFilter.disabled =>
                            s.text('没有已停用的插件', 'No disabled plugins'),
                          PluginRegistryFilter.attention =>
                            s.text('没有需要处理的插件', 'No plugins needing attention'),
                          _ => s.text('暂无已安装插件', 'No installed plugins'),
                        })
                : s.text('暂无已安装插件', 'No installed plugins'),
            message: filtered
                ? null
                : s.text(
                    '安装 .tpg 插件包，为会话扩展变量、状态栏与交互能力。',
                    'Install .tpg plugin packages to extend sessions with variables, status HUDs, and interactive features.',
                  ),
            actionLabel: filter == PluginRegistryFilter.installed && !hasQuery
                ? s.text('安装插件包', 'Install Plugin Package')
                : filtered
                ? s.text('清除筛选', 'Clear Filters')
                : s.text('安装插件包', 'Install Plugin Package'),
            onAction: filter == PluginRegistryFilter.installed && !hasQuery
                ? (busy ? null : onImport)
                : filtered
                ? onClearFilters
                : (busy ? null : onImport),
          )
        else
          ..._buildSections(context),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: context.nyx.muted,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    ),
  );
}

class _RegistryStateCard extends StatelessWidget {
  const _RegistryStateCard({
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.error = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: error,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: (error
                            ? theme.colorScheme.error
                            : theme.colorScheme.primary)
                        .withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    icon,
                    color: error ? theme.colorScheme.error : context.nyx.muted,
                    size: 26,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
              if (message != null) ...[
                const SizedBox(height: 6),
                Text(
                  message!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.nyx.muted,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              if (actionLabel != null) ...[
                const SizedBox(height: 14),
                FilledButton.tonal(
                  onPressed: onAction,
                  child: Text(actionLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PluginIconAvatar extends StatelessWidget {
  const _PluginIconAvatar({
    required this.entry,
    this.size = 44,
    this.iconSize = 22,
  });

  final PluginRegistryEntry entry;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = entry.installed && entry.enabled;
    final bg = active
        ? theme.colorScheme.primary.withValues(alpha: 0.1)
        : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.75);
    final fg = active ? theme.colorScheme.primary : context.nyx.muted;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(size * 0.28),
            ),
            alignment: Alignment.center,
            child: Icon(_pluginGlyph(entry), size: iconSize, color: fg),
          ),
          if (entry.isAppProvided)
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.verified_rounded,
                  size: 13,
                  color: active
                      ? theme.colorScheme.primary
                      : context.nyx.muted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

