// 将 NyxCard 声明式状态原语映射为宿主拥有的只读 Flutter 组件。
import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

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

/// 渲染值、进度条、徽章、安全文本模板与分隔线五种叶原语。
final class NyxCardNativeLeafPrimitive extends StatelessWidget {
  const NyxCardNativeLeafPrimitive({
    super.key,
    required this.label,
    required this.metadata,
  });

  final String label;
  final Map<String, Object?> metadata;

  static ({Color container, Color foreground, Color accent})? _toneColors(
    ColorScheme scheme,
    Object? rawTone,
  ) => switch (rawTone) {
    'positive' => (
      container: scheme.primaryContainer,
      foreground: scheme.onPrimaryContainer,
      accent: scheme.primary,
    ),
    'warning' => (
      container: scheme.tertiaryContainer,
      foreground: scheme.onTertiaryContainer,
      accent: scheme.tertiary,
    ),
    'danger' => (
      container: scheme.errorContainer,
      foreground: scheme.onErrorContainer,
      accent: scheme.error,
    ),
    'accent' => (
      container: scheme.secondaryContainer,
      foreground: scheme.onSecondaryContainer,
      accent: scheme.secondary,
    ),
    'neutral' => (
      container: scheme.surfaceContainerHighest,
      foreground: scheme.onSurfaceVariant,
      accent: scheme.outline,
    ),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kind = metadata['kind'];
    if (kind == 'divider') {
      final title = label.trim();
      if (title.isEmpty) {
        return const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Divider(height: 1),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            const Expanded(child: Divider(height: 1)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                title,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const Expanded(child: Divider(height: 1)),
          ],
        ),
      );
    }
    final s = NyxStrings.of(context);
    final rawValue = metadata['value'];
    final display = metadata['displayText'];
    final value = display is String ? display : switch (rawValue) {
      String text => text,
      bool flag => flag ? s.text('是', 'Yes') : s.text('否', 'No'),
      num number when number.isFinite => '$number',
      _ => '—',
    };
    final rawProgress = metadata['progress'];
    final progress = kind == 'bar' && rawProgress is num && rawProgress.isFinite
        ? rawProgress.clamp(0.0, 1.0).toDouble()
        : null;
    final tone = _toneColors(theme.colorScheme, metadata['tone']);
    final valueStyle = tone == null
        ? theme.textTheme.bodyMedium
        : theme.textTheme.bodyMedium?.copyWith(color: tone.accent);
    final text = kind == 'text'
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.labelMedium),
              const SizedBox(height: 2),
              Text(value, style: valueStyle),
            ],
          )
        : Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '$label：'),
                TextSpan(
                  text: value,
                  style: kind == 'badge' ? theme.textTheme.bodyMedium : valueStyle,
                ),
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
                  color: tone?.container ?? theme.colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(
                      color:
                          tone?.foreground ??
                          theme.colorScheme.onSecondaryContainer,
                    ),
                    child: text,
                  ),
                ),
              )
            else
              text,
            if (progress != null) ...[
              const SizedBox(height: 4),
              LinearProgressIndicator(
                value: progress,
                color: tone?.accent,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 渲染最多 24 个白名单叶项的单层分组，支持 column/wrap/grid 布局。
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
            !const {
              'value',
              'bar',
              'badge',
              'text',
              'divider',
            }.contains(child['kind'])) {
          continue;
        }
        final title = child['label'];
        if (title is! String ||
            (child['kind'] != 'divider' && title.trim().isEmpty)) {
          continue;
        }
        children.add(NyxCardNativeLeafPrimitive(label: title, metadata: child));
      }
    }
    if (children.isEmpty) return const SizedBox.shrink();
    final layout = metadata['layout'];
    final rawColumns = metadata['columns'];
    final columns = rawColumns is int ? rawColumns.clamp(2, 4) : 2;
    final Widget content = switch (layout) {
      'wrap' => Wrap(spacing: 4, runSpacing: 4, children: children),
      'grid' => LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : 320.0;
          final cellWidth = (width / columns).clamp(80.0, width);
          return Wrap(
            children: [
              for (final child in children)
                SizedBox(width: cellWidth, child: child),
            ],
          );
        },
      ),
      _ => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    };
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
