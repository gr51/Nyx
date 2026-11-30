// 使用原生主题与语义渲染只读 HUD 叶项、格式化文本和可折叠分组。
import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:material_ui/material_ui.dart';

import '../../domain/models/plugin_abi_v2.dart';

final class StatusHudContribution extends StatelessWidget {
  const StatusHudContribution({
    super.key,
    required this.item,
    required this.icon,
    this.onPressed,
  });

  final PluginSlotContribution item;
  final Widget icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    if (onPressed case final action?) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: action,
          icon: icon,
          label: Text(item.label),
        ),
      );
    }
    if (item.metadata['kind'] == 'group') {
      return _StatusHudGroup(
        key: ValueKey((item.pluginId, item.contributionId)),
        label: item.label,
        metadata: item.metadata,
      );
    }
    return _StatusHudLeaf(label: item.label, metadata: item.metadata);
  }
}

/// 展开/折叠仅是本地 UI 状态，不调用插件动作或改变任何会话变量。
final class _StatusHudGroup extends StatelessWidget {
  const _StatusHudGroup({super.key, required this.label, required this.metadata});

  final String label;
  final Map<String, Object?> metadata;

  @override
  Widget build(BuildContext context) {
    final raw = metadata['children'];
    final children = <Widget>[];
    if (raw is List<Object?>) {
      // 其他插件也能贡献 HUD 元数据；这里保持单层、有限个白名单叶项。
      for (final child in raw.take(24)) {
        if (child is! Map<String, Object?> ||
            !const {'value', 'bar', 'badge', 'text'}.contains(child['kind'])) {
          continue;
        }
        final title = child['label'];
        if (title is! String || title.trim().isEmpty) continue;
        children.add(_StatusHudLeaf(label: title, metadata: child));
      }
    }
    if (children.isEmpty) return const SizedBox.shrink();
    final Widget content = metadata['layout'] == 'wrap'
        ? Wrap(spacing: 4, runSpacing: 4, children: children)
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          );
    final heading = Text(label, style: Theme.of(context).textTheme.titleSmall);
    if (metadata['collapsible'] == true) {
      return ExpansionTile(
        minTileHeight: 48,
        tilePadding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
        childrenPadding: const EdgeInsetsDirectional.only(bottom: 6),
        initiallyExpanded: metadata['initiallyExpanded'] != false,
        maintainState: true,
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        title: heading,
        children: [content],
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 12, 2),
            child: heading,
          ),
          content,
        ],
      ),
    );
  }
}

final class _StatusHudLeaf extends StatelessWidget {
  const _StatusHudLeaf({required this.label, required this.metadata});

  final String label;
  final Map<String, Object?> metadata;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rawValue = metadata['value'];
    // 老插件只提供 value；新原生卡提供宿主求值后的纯文本。
    final display = metadata['displayText'];
    final value = display is String ? display : switch (rawValue) {
      String text => text,
      bool flag => flag ? '是' : '否',
      num number when number.isFinite => '$number',
      _ => '—',
    };
    final rawProgress = metadata['progress'];
    final kind = metadata['kind'];
    final progress = kind == 'bar' && rawProgress is num && rawProgress.isFinite
        ? rawProgress.clamp(0.0, 1.0).toDouble()
        : null;
    final text = kind == 'text'
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.labelMedium),
              const SizedBox(height: 2),
              Text(value, style: theme.textTheme.bodyMedium),
            ],
          )
        : Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '$label：'),
                TextSpan(text: value, style: theme.textTheme.bodyMedium),
              ],
            ),
            style: theme.textTheme.labelMedium,
          );
    return Semantics(
      role: progress == null ? null : SemanticsRole.progressBar,
      label: label,
      value: progress == null ? value : '$value，${(progress * 100).round()}%',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 12, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (kind == 'badge')
              DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
                    child: text,
                  ),
                ),
              )
            else
              text,
            if (progress != null) ...[
              const SizedBox(height: 4),
              LinearProgressIndicator(value: progress),
            ],
          ],
        ),
      ),
    );
  }
}
