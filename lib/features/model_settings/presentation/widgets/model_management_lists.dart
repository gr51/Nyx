// 展示供应商和路由管理卡片，编辑与当前选择分离，手动成员切换不选择路由目标。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_action_sheet.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_provider.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/models/model_target.dart';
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
    this.activeProviderId,
  });
  final List<ModelProvider> providers;
  final bool busy;
  final ValueChanged<ModelProvider> onEdit, onDuplicate, onDelete;
  final String? activeProviderId;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      itemCount: providers.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final provider = providers[index];
        final active = provider.id == activeProviderId;
        return Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 4, 8, 4),
            title: _ManagementTitle(name: provider.name, active: active),
            subtitle: Text(
              s.text(
                '${provider.modelIds.length} 个模型',
                '${provider.modelIds.length} model(s)',
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: busy ? null : () => onEdit(provider),
            trailing: IconButton(
              tooltip: s.text('供应商操作', 'Provider actions'),
              icon: const Icon(Icons.more_vert_rounded),
              onPressed: busy
                  ? null
                  : () async {
                      final action = await showNyxActionSheet<String>(
                        context: context,
                        title: provider.name,
                        actions: [
                          NyxSheetAction(
                            value: 'duplicate',
                            label: s.text('复制为新项', 'Duplicate'),
                            icon: Icons.copy_outlined,
                          ),
                          NyxSheetAction(
                            value: 'delete',
                            label: s.delete,
                            icon: Icons.delete_outline_rounded,
                            destructive: true,
                          ),
                        ],
                      );
                      if (action == null || !context.mounted) return;
                      if (action == 'duplicate') onDuplicate(provider);
                      if (action == 'delete') onDelete(provider);
                    },
            ),
          ),
        );
      },
    );
  }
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    final groups = configuration.groups;
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      itemCount: groups.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final group = groups[index];
        final active =
            configuration.currentTarget == RoutingModelTarget(group.id);
        final picked = group.picked;
        final pickedLabel = picked == null
            ? s.text('未选择', 'Not selected')
            : '${configuration.provider(picked.providerId)?.name ?? ''} / ${picked.modelId}';
        return Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                contentPadding: const EdgeInsetsDirectional.fromSTEB(
                  16,
                  4,
                  8,
                  4,
                ),
                title: _ManagementTitle(name: group.name, active: active),
                subtitle: Text(
                  s.text(
                    '${routingStrategyLabel(group.strategy, context)} · ${group.members.length} 个模型',
                    '${routingStrategyLabel(group.strategy, context)} · ${group.members.length} model(s)',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: busy ? null : () => onEdit(group),
                trailing: IconButton(
                  tooltip: s.text('路由操作', 'Route actions'),
                  icon: const Icon(Icons.more_vert_rounded),
                  onPressed: busy
                      ? null
                      : () async {
                          final action = await showNyxActionSheet<String>(
                            context: context,
                            title: group.name,
                            actions: [
                              NyxSheetAction(
                                value: 'duplicate',
                                label: s.text('复制为新项', 'Duplicate'),
                                icon: Icons.copy_outlined,
                              ),
                              NyxSheetAction(
                                value: 'delete',
                                label: s.delete,
                                icon: Icons.delete_outline_rounded,
                                destructive: true,
                              ),
                            ],
                          );
                          if (action == null || !context.mounted) return;
                          if (action == 'duplicate') onDuplicate(group);
                          if (action == 'delete') onDelete(group);
                        },
                ),
              ),
              if (group.strategy == ModelRoutingStrategy.manual) ...[
                const Divider(height: 1),
                ExpansionTile(
                  shape: const Border(),
                  collapsedShape: const Border(),
                  tilePadding: const EdgeInsetsDirectional.fromSTEB(
                    16,
                    0,
                    12,
                    0,
                  ),
                  title: Text(
                    s.text('手动使用', 'Manual selection'),
                    style: theme.textTheme.bodyMedium,
                  ),
                  subtitle: Text(
                    pickedLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  children: [
                    const Divider(height: 1),
                    for (final (memberIndex, member)
                        in group.members.indexed) ...[
                      if (memberIndex > 0) const Divider(height: 1),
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
                        selected: picked == member,
                        contentPadding: const EdgeInsetsDirectional.fromSTEB(
                          20,
                          0,
                          12,
                          0,
                        ),
                        onTap: busy ? null : () => onPick(group, member),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ManagementTitle extends StatelessWidget {
  const _ManagementTitle({required this.name, required this.active});

  final String name;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final text = Text(name, maxLines: 1, overflow: TextOverflow.ellipsis);
    if (!active) return text;
    return OverflowBar(
      spacing: 8,
      overflowSpacing: 4,
      children: [
        text,
        ModelStatusBadge(
          label: NyxStrings.tr(context, '使用中', 'Active'),
          highlighted: true,
        ),
      ],
    );
  }
}
