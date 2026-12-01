// 将 NyxCard 声明式状态原语映射为宿主拥有的只读 Flutter 组件。
import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:material_ui/material_ui.dart';

/// 仅消费宿主已投影的显示数据；不会解释卡片脚本或创建任意 Widget。
final class NyxCardNativePrimitive extends StatelessWidget {
  const NyxCardNativePrimitive({
    super.key,
    required this.label,
    required this.metadata,
  });

  final String label;
  final Map<String, Object?> metadata;

  @override
  Widget build(BuildContext context) {
    if (metadata['kind'] == 'group') {
      return NyxCardNativeGroupPrimitive(label: label, metadata: metadata);
    }
    return NyxCardNativeLeafPrimitive(label: label, metadata: metadata);
  }
}

/// 渲染值、进度条、徽章与安全文本模板四种叶原语。
final class NyxCardNativeLeafPrimitive extends StatelessWidget {
  const NyxCardNativeLeafPrimitive({
    super.key,
    required this.label,
    required this.metadata,
  });

  final String label;
  final Map<String, Object?> metadata;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rawValue = metadata['value'];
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

/// 渲染最多 24 个白名单叶项的单层分组。
final class NyxCardNativeGroupPrimitive extends StatelessWidget {
  const NyxCardNativeGroupPrimitive({
    super.key,
    required this.label,
    required this.metadata,
  });

  final String label;
  final Map<String, Object?> metadata;

  @override
  Widget build(BuildContext context) {
    final raw = metadata['children'];
    final children = <Widget>[];
    if (raw is List<Object?>) {
      for (final child in raw.take(24)) {
        if (child is! Map<String, Object?> ||
            !const {'value', 'bar', 'badge', 'text'}.contains(child['kind'])) {
          continue;
        }
        final title = child['label'];
        if (title is! String || title.trim().isEmpty) continue;
        children.add(NyxCardNativeLeafPrimitive(label: title, metadata: child));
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
