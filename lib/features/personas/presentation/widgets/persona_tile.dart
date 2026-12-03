// 展示人设列表中的一项：头像、名字、默认标记、描述摘要与操作菜单。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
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
    final summary = persona.description.trim();
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
      horizontalTitleGap: 12,
      leading: PersonaAvatar(name: persona.name, avatarId: persona.avatarId),
      title: Row(
        children: [
          Flexible(
            child: Text(
              persona.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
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
                      '默认',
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
      trailing: PopupMenuButton<PersonaAction>(
        enabled: onAction != null,
        tooltip: '${persona.name}操作',
        icon: const Icon(Icons.more_vert),
        onSelected: onAction,
        itemBuilder: (_) => [
          const PopupMenuItem(value: PersonaAction.edit, child: Text('编辑')),
          isDefault
              ? const PopupMenuItem(
                  value: PersonaAction.clearDefault,
                  child: Text('取消默认'),
                )
              : const PopupMenuItem(
                  value: PersonaAction.makeDefault,
                  child: Text('设为默认'),
                ),
          if (canExport) const PopupMenuItem(value: PersonaAction.export, child: Text('导出')),
          const PopupMenuItem(value: PersonaAction.delete, child: Text('删除')),
        ],
      ),
    );
  }
}
