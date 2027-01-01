// 展示人设列表中的一项：头像、名字、默认标记、描述摘要与操作菜单。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_action_sheet.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

import '../../domain/models/persona.dart';
import 'persona_avatar.dart';

enum PersonaAction { edit, makeDefault, clearDefault, delete, export }

class PersonaTile extends StatelessWidget {
  const PersonaTile({
    super.key,
    required this.persona,
    required this.isDefault,
    required this.onAction,
    this.canExport = false,
  });

  final Persona persona;
  final bool isDefault;
  final bool canExport;

  /// Null while the list cannot be changed.
  final ValueChanged<PersonaAction>? onAction;

  @override
  Widget build(BuildContext context) {
    final tokens = context.nyx;
    final s = NyxStrings.of(context);
    final summary = persona.description.trim();
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      horizontalTitleGap: 14,
      leading: PersonaAvatar(name: persona.name, avatarId: persona.avatarId),
      title: Row(
        children: [
          Flexible(
            child: Text(
              persona.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: NyxMotion.duration(context),
            switchInCurve: NyxMotion.curve,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(scale: animation, child: child),
            ),
            child: isDefault
                ? Container(
                    key: const ValueKey('default'),
                    margin: const EdgeInsetsDirectional.only(start: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.accent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      s.text('默认', 'Default'),
                      maxLines: 1,
                      softWrap: false,
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: tokens.accentText),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
      subtitle: summary.isEmpty
          ? null
          : Text(summary, maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: onAction == null ? null : () => onAction!(PersonaAction.edit),
      trailing: IconButton(
        tooltip: s.text('${persona.name}操作', 'Actions for ${persona.name}'),
        icon: const Icon(Icons.more_vert_rounded),
        onPressed: onAction == null
            ? null
            : () async {
                final action = await showNyxActionSheet<PersonaAction>(
                  context: context,
                  title: persona.name,
                  actions: [
                    NyxSheetAction(
                      value: PersonaAction.edit,
                      label: s.text('编辑', 'Edit'),
                      icon: Icons.edit_outlined,
                    ),
                    isDefault
                        ? NyxSheetAction(
                            value: PersonaAction.clearDefault,
                            label: s.text('取消默认', 'Remove Default'),
                            icon: Icons.star_outline_rounded,
                          )
                        : NyxSheetAction(
                            value: PersonaAction.makeDefault,
                            label: s.text('设为默认', 'Set as Default'),
                            icon: Icons.star_rounded,
                          ),
                    if (canExport)
                      NyxSheetAction(
                        value: PersonaAction.export,
                        label: s.text('导出', 'Export'),
                        icon: Icons.file_upload_outlined,
                      ),
                    NyxSheetAction(
                      value: PersonaAction.delete,
                      label: s.delete,
                      icon: Icons.delete_outline_rounded,
                      destructive: true,
                    ),
                  ],
                );
                if (action != null && context.mounted) onAction!(action);
              },
      ),
    );
  }
}
