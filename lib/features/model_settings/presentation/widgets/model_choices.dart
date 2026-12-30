// 复用已添加模型和本地路由的列表数据与选择行，始终保留供应商身份。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_target.dart';

final class ModelChoice<T> {
  const ModelChoice({
    required this.value,
    required this.label,
    this.source = '',
    this.providerId,
    this.keyValue,
    this.isGroup = false,
  });
  final T value;
  final String label;
  final String source;
  final String? providerId;
  final String? keyValue;
  final bool isGroup;
  bool matches(String query) =>
      '$source $label'.toLowerCase().contains(query.trim().toLowerCase());
}

List<ModelChoice<ModelReference>> configuredModels(
  ModelConfiguration configuration,
) => [
  for (final provider in configuration.providers)
    for (final id in provider.modelIds)
      ModelChoice(
        value: ModelReference(providerId: provider.id, modelId: id),
        label: id,
        source: provider.name,
        providerId: provider.id,
      ),
];

List<ModelChoice<ModelTarget>> configuredTargets(
  ModelConfiguration configuration, [
  NyxStrings? s,
]) => [
  for (final group in configuration.groups)
    ModelChoice(
      value: RoutingModelTarget(group.id),
      label: group.name,
      source: s?.text('路由组', 'Routing Group') ?? '路由组',
      keyValue: 'route-target:${group.id}',
      isGroup: true,
    ),
  for (final choice in configuredModels(configuration))
    ModelChoice(
      value: DirectModelTarget(choice.value),
      label: choice.label,
      source: choice.source,
      providerId: choice.providerId,
      keyValue: choice.keyValue,
    ),
];

/// Compact pill badge used across model settings lists and choice rows.
class ModelStatusBadge extends StatelessWidget {
  const ModelStatusBadge({
    super.key,
    required this.label,
    this.highlighted = false,
  });

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final tokens = context.nyx;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: highlighted ? tokens.accent : tokens.surfaceAlt,
        borderRadius: BorderRadius.circular(999),
        border: highlighted ? null : Border.all(color: tokens.border),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: highlighted ? tokens.accentText : tokens.muted,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class ModelChoiceTile<T> extends StatelessWidget {
  const ModelChoiceTile({
    super.key,
    required this.choice,
    required this.selected,
    required this.onTap,
    this.multiple = false,
    this.showSource = true,
    this.subtitleText,
    this.contentPadding,
    this.useActionLabel,
    this.onClearSelection,
    this.clearActionLabel,
    this.onConfigure,
    this.hasCustomConfig = false,
  });
  final ModelChoice<T> choice;
  final bool selected;
  final VoidCallback? onTap;
  final bool multiple;
  final bool showSource;
  final String? subtitleText;
  final EdgeInsetsGeometry? contentPadding;
  final String? useActionLabel;
  final VoidCallback? onClearSelection;
  final String? clearActionLabel;
  final VoidCallback? onConfigure;
  final bool hasCustomConfig;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final showBadge = !multiple && showSource && choice.isGroup;
    final resolvedSubtitle =
        subtitleText ??
        (showSource && choice.source.isNotEmpty
            ? (choice.isGroup
                  ? NyxStrings.tr(context, '路由组', 'Routing Group')
                  : choice.source)
            : null);
    final titleText = Text(
      choice.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: !multiple && selected
          ? theme.textTheme.titleMedium?.copyWith(
              color: colors.primary,
              fontWeight: FontWeight.w600,
            )
          : null,
    );
    final configureButton = !multiple && onConfigure != null
        ? IconButton(
            key: ValueKey(
              'model-choice-settings:${choice.providerId ?? ''}:${choice.label}',
            ),
            tooltip: NyxStrings.tr(context, '模型高级设置', 'Model settings'),
            onPressed: onConfigure,
            icon: Icon(
              Icons.tune_rounded,
              size: 19,
              color: hasCustomConfig
                  ? colors.primary
                  : colors.onSurfaceVariant,
            ),
          )
        : null;
    final trailingChildren = <Widget>[
      if (!multiple && selected) ...[
        if (onClearSelection != null) ...[
          TextButton(
            key: const Key('model-settings-clear-selection'),
            onPressed: onClearSelection,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 36),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              visualDensity: VisualDensity.compact,
              foregroundColor: colors.onSurfaceVariant,
            ),
            child: Text(
              clearActionLabel ?? NyxStrings.tr(context, '取消使用', 'Clear'),
            ),
          ),
          const SizedBox(width: 2),
        ],
        Icon(
          Icons.check_rounded,
          color: colors.primary,
          semanticLabel: NyxStrings.tr(context, '当前选择', 'Selected'),
        ),
      ] else if (!multiple && useActionLabel != null && onTap != null)
        TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            minimumSize: const Size(52, kMinInteractiveDimension),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            visualDensity: VisualDensity.standard,
          ),
          child: Text(useActionLabel!),
        ),
      ?configureButton,
    ];
    return Semantics(
      selected: multiple ? null : selected,
      checked: multiple ? selected : null,
      child: ListTile(
        key: ValueKey(
          choice.keyValue ??
              'model-choice:${choice.providerId ?? choice.label}:${choice.label}',
        ),
        contentPadding: contentPadding,
        title: showBadge
            ? OverflowBar(
                spacing: 8,
                overflowSpacing: 4,
                children: [
                  titleText,
                  ModelStatusBadge(label: NyxStrings.tr(context, '路由', 'Route')),
                ],
              )
            : titleText,
        subtitle: resolvedSubtitle != null
            ? Text(
                resolvedSubtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: subtitleText != null
                    ? theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      )
                    : null,
              )
            : null,
        leading: multiple
            ? Icon(
                selected
                    ? Icons.check_box_rounded
                    : Icons.check_box_outline_blank_rounded,
                color: selected ? colors.primary : colors.onSurfaceVariant,
              )
            : null,
        trailing: trailingChildren.isEmpty
            ? null
            : trailingChildren.length == 1
            ? trailingChildren.single
            : Row(mainAxisSize: MainAxisSize.min, children: trailingChildren),
        selected: selected,
        onTap: onTap,
      ),
    );
  }
}
