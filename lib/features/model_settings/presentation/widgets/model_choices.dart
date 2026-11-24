// 复用已添加模型和本地路由的列表数据与选择行，始终保留供应商身份。
import 'package:material_ui/material_ui.dart';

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
  });
  final T value;
  final String label;
  final String source;
  final String? providerId;
  final String? keyValue;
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
  ModelConfiguration configuration,
) => [
  for (final group in configuration.groups)
    ModelChoice(
      value: RoutingModelTarget(group.id),
      label: group.name,
      source: '路由组',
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

class ModelChoiceTile<T> extends StatelessWidget {
  const ModelChoiceTile({
    super.key,
    required this.choice,
    required this.selected,
    required this.onTap,
    this.multiple = false,
    this.showSource = true,
    this.contentPadding,
  });
  final ModelChoice<T> choice;
  final bool selected;
  final VoidCallback? onTap;
  final bool multiple;
  final bool showSource;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: multiple ? null : selected,
    checked: multiple ? selected : null,
    child: ListTile(
      key: ValueKey(
        choice.keyValue ??
            'model-choice:${choice.providerId ?? choice.label}:${choice.label}',
      ),
      contentPadding: contentPadding,
      title: Text(choice.label),
      subtitle: showSource && choice.source.isNotEmpty
          ? Text(choice.source)
          : null,
      leading: multiple
          ? Icon(
              selected
                  ? Icons.check_box_outlined
                  : Icons.check_box_outline_blank,
            )
          : null,
      trailing: !multiple && selected
          ? const Icon(Icons.check_rounded, semanticLabel: '当前选择')
          : null,
      selected: selected,
      onTap: onTap,
    ),
  );
}
