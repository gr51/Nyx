// 展示供应商和路由管理行，编辑与当前选择分离，手动成员切换不选择路由目标。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_provider.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_routing_group.dart';
import '../view_models/model_routing_view_model.dart';
import 'model_choices.dart';

class ModelProviderList extends StatelessWidget {
  const ModelProviderList({
    super.key,
    required this.providers,
    required this.busy,
    required this.onEdit,
    required this.onDuplicate,
    required this.onDelete,
  });
  final List<ModelProvider> providers;
  final bool busy;
  final ValueChanged<ModelProvider> onEdit, onDuplicate, onDelete;
  @override
  Widget build(BuildContext context) => ListView(
    children: [
      for (final provider in providers)
        ListTile(
          title: Text(provider.name),
          subtitle: Text('${provider.modelIds.length} 个模型'),
          onTap: busy ? null : () => onEdit(provider),
          trailing: PopupMenuButton<String>(
            tooltip: '供应商操作',
            enabled: !busy,
            onSelected: (action) {
              if (action == 'duplicate') onDuplicate(provider);
              if (action == 'delete') onDelete(provider);
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'duplicate', child: Text('复制为新项')),
              const PopupMenuItem(value: 'delete', child: Text('删除')),
            ],
          ),
        ),
    ],
  );
}

class ModelRoutingList extends StatelessWidget {
  const ModelRoutingList({
    super.key,
    required this.configuration,
    required this.busy,
    required this.onEdit,
    required this.onDuplicate,
    required this.onDelete,
    required this.onPick,
  });
  final ModelConfiguration configuration;
  final bool busy;
  final ValueChanged<ModelRoutingGroup> onEdit, onDuplicate, onDelete;
  final void Function(ModelRoutingGroup, ModelReference) onPick;
  @override
  Widget build(BuildContext context) => ListView(
    children: [
      for (final group in configuration.groups)
        Column(
          children: [
            ListTile(
              title: Text(group.name),
              subtitle: Text(
                '${routingStrategyLabel(group.strategy)} · ${group.members.length} 个模型',
              ),
              onTap: busy ? null : () => onEdit(group),
              trailing: PopupMenuButton<String>(
                tooltip: '路由操作',
                enabled: !busy,
                onSelected: (action) {
                  if (action == 'duplicate') onDuplicate(group);
                  if (action == 'delete') onDelete(group);
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'duplicate', child: Text('复制为新项')),
                  const PopupMenuItem(value: 'delete', child: Text('删除')),
                ],
              ),
            ),
            if (group.strategy == ModelRoutingStrategy.manual)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 20),
                child: ExpansionTile(
                  title: const Text('手动使用'),
                  subtitle: Text(
                    group.picked == null
                        ? '未选择'
                        : '${configuration.provider(group.picked!.providerId)?.name ?? ''} / ${group.picked!.modelId}',
                  ),
                  children: [
                    for (final member in group.members)
                      ModelChoiceTile(
                        choice: ModelChoice(
                          value: member,
                          label: member.modelId,
                          source:
                              configuration.provider(member.providerId)?.name ??
                              '',
                          providerId: member.providerId,
                          keyValue:
                              'route-member:${group.id}:${member.providerId}:${member.modelId}',
                        ),
                        selected: group.picked == member,
                        contentPadding: const EdgeInsetsDirectional.only(
                          start: 52,
                          end: 16,
                        ),
                        onTap: busy ? null : () => onPick(group, member),
                      ),
                  ],
                ),
              ),
          ],
        ),
    ],
  );
}
