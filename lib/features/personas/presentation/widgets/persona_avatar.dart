// 以名字首字展示人设头像，供人设列表与会话内选择共用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

class PersonaAvatar extends StatelessWidget {
  const PersonaAvatar({super.key, required this.name, this.size = 40});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = context.nyx;
    // The name is always shown next to the avatar, so it adds nothing here.
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: tokens.surfaceAlt,
          shape: BoxShape.circle,
          border: Border.all(color: tokens.border),
        ),
        child: Text(
          name.trim().characters.firstOrNull ?? '',
          style: TextStyle(
            color: tokens.text,
            fontSize: size * 0.42,
            fontWeight: FontWeight.w600,
            height: 1,
          ),
        ),
      ),
    );
  }
}
