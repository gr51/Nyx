// 在删除前展示路由引用，并要求显式清除或替换受影响的当前目标。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/models/model_target.dart';
import 'model_catalog_dialog.dart';
import 'model_choices.dart';

Future<String?> showModelReferences(
  BuildContext context,
  List<ModelRoutingGroup> groups,
) => showDialog<String>(
  context: context,
  animationStyle: modelDialogAnimation(context),
  builder: (context) => AlertDialog(
    title: const Text('先移除路由引用'),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final group in groups)
              ListTile(
                title: Text(group.name),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).pop(group.id),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
    ],
  ),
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
}) => showDialog<ModelDeletion>(
  context: context,
  animationStyle: modelDialogAnimation(context),
  builder: (context) => _DeleteDialog(
    title: title,
    affectsCurrent: affectsCurrent,
    remaining: remaining,
    clearOnly: clearOnly,
  ),
);

class _DeleteDialog extends StatefulWidget {
  const _DeleteDialog({
    required this.title,
    required this.affectsCurrent,
    required this.remaining,
    required this.clearOnly,
  });
  final String title;
  final bool affectsCurrent;
  final ModelConfiguration remaining;
  final bool clearOnly;
  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  bool _chosen = false;
  ModelTarget? _replacement;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: widget.clearOnly
        ? const Text('清除当前模型或路由选择？')
        : widget.affectsCurrent
        ? SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ModelChoiceTile<ModelTarget?>(
                    choice: const ModelChoice(
                      value: null,
                      label: '清除当前选择',
                      keyValue: 'delete-clear-current',
                    ),
                    selected: _chosen && _replacement == null,
                    onTap: () => setState(() {
                      _chosen = true;
                      _replacement = null;
                    }),
                  ),
                  for (final choice in configuredTargets(widget.remaining))
                    ModelChoiceTile(
                      choice: ModelChoice(
                        value: choice.value,
                        label: choice.label,
                        source: choice.source,
                        providerId: choice.providerId,
                        keyValue:
                            'delete-target:${choice.providerId ?? choice.source}:${choice.label}',
                      ),
                      selected: _chosen && _replacement == choice.value,
                      onTap: () => setState(() {
                        _chosen = true;
                        _replacement = choice.value;
                      }),
                    ),
                ],
              ),
            ),
          )
        : null,
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      TextButton(
        key: const Key('model-delete-confirm'),
        style: TextButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.error,
        ),
        onPressed: !widget.affectsCurrent || _chosen
            ? () => Navigator.of(context).pop(ModelDeletion(_replacement))
            : null,
        child: Text(widget.clearOnly ? '清除' : '删除'),
      ),
    ],
  );
}
