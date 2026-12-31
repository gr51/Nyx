// 人设编辑页顶部的头像选择入口：点击选图，已有头像时可移除。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import 'persona_avatar.dart';

class PersonaAvatarPicker extends StatelessWidget {
  const PersonaAvatarPicker({
    super.key,
    required this.name,
    required this.avatarId,
    required this.busy,
    required this.onPick,
    required this.onRemove,
  });

  static const _size = 88.0;

  final String name;
  final String? avatarId;
  final bool busy;

  /// Null while an image cannot be chosen.
  final VoidCallback? onPick;

  /// Null when there is no avatar to remove.
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.nyx;
    final badge = Positioned(
      right: 0,
      bottom: 0,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: tokens.accent,
          shape: BoxShape.circle,
          border: Border.all(
            color: Theme.of(context).scaffoldBackgroundColor,
            width: 2,
          ),
        ),
        child: busy
            ? Padding(
                padding: const EdgeInsets.all(6),
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: tokens.accentText,
                ),
              )
            : Icon(
                avatarId == null ? Icons.add_rounded : Icons.edit_rounded,
                size: 16,
                color: tokens.accentText,
              ),
      ),
    );
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            label: avatarId == null
                ? NyxStrings.tr(context, '选择头像', 'Choose Avatar')
                : NyxStrings.tr(context, '更换头像', 'Change Avatar'),
            child: InkResponse(
              key: const Key('persona-avatar-pick'),
              onTap: onPick,
              radius: _size / 2 + 6,
              child: SizedBox(
                width: _size,
                height: _size,
                child: Stack(
                  children: [
                    PersonaAvatar(name: name, avatarId: avatarId, size: _size),
                    badge,
                  ],
                ),
              ),
            ),
          ),
          if (onRemove != null) ...[
            const SizedBox(height: 6),
            TextButton(
              key: const Key('persona-avatar-remove'),
              onPressed: onRemove,
              child: Text(NyxStrings.tr(context, '移除头像', 'Remove Avatar')),
            ),
          ],
        ],
      ),
    );
  }
}
