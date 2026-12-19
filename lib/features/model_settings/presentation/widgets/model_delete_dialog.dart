// 在删除前展示路由引用，并要求显式清除或替换受影响的当前目标。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/models/model_target.dart';
import '../view_models/model_routing_view_model.dart';
import 'model_catalog_dialog.dart';
import 'model_choices.dart';

Future<String?> showModelReferences(
  BuildContext context,
  List<ModelRoutingGroup> groups,
) => showDialog<String>(
  context: context,
  animationStyle: modelDialogAnimation(context),
  builder: (context) {
    final theme = Theme.of(context);
    final tokens = context.nyx;
    final s = NyxStrings.of(context);
    return AlertDialog(
      title: Text(s.text('先移除路由引用', 'Remove route references first')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400, maxHeight: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              s.text(
                '以下路由组正引用此项，点击前往移除：',
                'Referenced by these routing groups. Tap to remove:',
              ),
              style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: _DialogOptionFrame(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (index, group) in groups.indexed) ...[
                        if (index > 0) const Divider(height: 1),
                        ListTile(
                          title: Text(
                            group.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            s.text(
                              '${routingStrategyLabel(group.strategy, context)} · ${group.members.length} 个模型',
                              '${routingStrategyLabel(group.strategy, context)} · ${group.members.length} model(s)',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => Navigator.of(context).pop(group.id),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.cancel),
        ),
      ],
    );
  },
);

final class ModelDeletion {
  const ModelDeletion(this.replacement);
  final ModelTarget? replacement;
}

Future<ModelDeletion?> confirmModelDeletion(
  BuildContext context, {
  required String title,
  required bool affectsCurrent,
  required ModelConfiguration remaining,
  bool clearOnly = false,
  String? message,
}) => showDialog<ModelDeletion>(
  context: context,
  animationStyle: modelDialogAnimation(context),
  builder: (context) => _DeleteDialog(
    title: title,
    affectsCurrent: affectsCurrent,
    remaining: remaining,
    clearOnly: clearOnly,
    message: message,
  ),
);

class _DeleteDialog extends StatefulWidget {
  const _DeleteDialog({
    required this.title,
    required this.affectsCurrent,
    required this.remaining,
    required this.clearOnly,
    this.message,
  });
  final String title;
  final bool affectsCurrent;
  final ModelConfiguration remaining;
  final bool clearOnly;
  final String? message;
  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  bool _chosen = false;
  ModelTarget? _replacement;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = context.nyx;
    final s = NyxStrings.of(context);
    final choices = widget.affectsCurrent
        ? configuredTargets(widget.remaining, s)
        : const <ModelChoice<ModelTarget>>[];
    return AlertDialog(
      title: Text(widget.title),
      content: widget.clearOnly
          ? Text(
              widget.message ??
                  s.text(
                    '将取消当前选中的模型或路由，已保存配置不受影响。',
                    'Clears the current model or route selection without affecting saved configurations.',
                  ),
              style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted),
            )
          : widget.affectsCurrent
          ? ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400, maxHeight: 340),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    s.text(
                      '此项正在使用中，请选择删除后的目标：',
                      'Currently in use. Choose a replacement target:',
                    ),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: _DialogOptionFrame(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ModelChoiceTile<ModelTarget?>(
                              choice: ModelChoice(
                                value: null,
                                label: s.text('清除当前选择', 'Clear selection'),
                                source: s.text(
                                  '暂不指定默认模型',
                                  'Leave default model unset',
                                ),
                                keyValue: 'delete-clear-current',
                              ),
                              selected: _chosen && _replacement == null,
                              onTap: () => setState(() {
                                _chosen = true;
                                _replacement = null;
                              }),
                            ),
                            for (final choice in choices) ...[
                              const Divider(height: 1),
                              ModelChoiceTile(
                                choice: ModelChoice(
                                  value: choice.value,
                                  label: choice.label,
                                  source: choice.source,
                                  providerId: choice.providerId,
                                  isGroup: choice.isGroup,
                                  keyValue:
                                      'delete-target:${choice.providerId ?? choice.source}:${choice.label}',
                                ),
                                selected:
                                    _chosen && _replacement == choice.value,
                                onTap: () => setState(() {
                                  _chosen = true;
                                  _replacement = choice.value;
                                }),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          : Text(
              widget.message ??
                  s.text('删除后无法撤销。', 'This action cannot be undone.'),
              style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted),
            ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.cancel),
        ),
        TextButton(
          key: const Key('model-delete-confirm'),
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          onPressed: !widget.affectsCurrent || _chosen
              ? () => Navigator.of(context).pop(ModelDeletion(_replacement))
              : null,
          child: Text(
            widget.clearOnly ? s.text('清除', 'Clear') : s.delete,
          ),
        ),
      ],
    );
  }
}

class _DialogOptionFrame extends StatelessWidget {
  const _DialogOptionFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.nyx;
    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
