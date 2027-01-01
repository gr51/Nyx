// 展示人设头像：有托管头像时显示图片，否则以名字首字展示，供人设列表、编辑页与会话共用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import 'persona_avatar_image.dart';

class PersonaAvatar extends StatelessWidget {
  const PersonaAvatar({
    super.key,
    required this.name,
    this.size = 40,
    this.avatarId,
  });

  final String name;
  final double size;

  /// Shown when set and a [PersonaAvatarScope] can read it.
  final String? avatarId;

  @override
  Widget build(BuildContext context) {
    final tokens = context.nyx;
    final repository = PersonaAvatarScope.maybeOf(context);
    final id = avatarId;
    final initial = Center(
      child: name.trim().isEmpty || name.trim() == '你'
          ? Icon(
              Icons.person_rounded,
              size: size * 0.54,
              color: tokens.accent,
            )
          : Text(
              name.trim().characters.firstOrNull ?? '',
              style: TextStyle(
                color: tokens.accent,
                fontSize: size * 0.42,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
    );
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    // The name is always shown next to the avatar, so it adds nothing here.
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tokens.accent.withValues(alpha: 0.22),
              tokens.surfaceAlt,
            ],
          ),
          shape: BoxShape.circle,
          border: Border.all(color: tokens.accent.withValues(alpha: 0.45)),
        ),
        child: id == null || repository == null
            ? initial
            : Image(
                image: ResizeImage(
                  PersonaAvatarImage(repository, id),
                  width: pixels,
                  height: pixels,
                  policy: ResizeImagePolicy.fit,
                ),
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => initial,
                frameBuilder: (_, child, frame, synchronous) =>
                    frame == null && !synchronous ? initial : child,
              ),
      ),
    );
  }
}
