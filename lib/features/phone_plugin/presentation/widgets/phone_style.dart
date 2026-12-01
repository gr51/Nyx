// 小手机界面的共享样式：从主题令牌取色、卡片强调色、联系人头像与时间格式。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';

import '../../domain/models/phone_config.dart';

/// 小手机配色：表面与文字跟随主题令牌，强调色可由卡片覆盖。
final class PhonePalette {
  PhonePalette._(this.tokens, this.accent, this.onAccent);

  factory PhonePalette.of(BuildContext context, PhoneConfig config) {
    final tokens = NyxSurfaceTokens.of(Theme.of(context));
    final custom = config.accentColor;
    if (custom == null) return PhonePalette._(tokens, tokens.accent, tokens.accentText);
    final accent = Color(custom);
    return PhonePalette._(tokens, accent, onColor(accent));
  }

  final NyxSurfaceTokens tokens;
  final Color accent;
  final Color onAccent;

  static Color onColor(Color background) =>
      ThemeData.estimateBrightnessForColor(background) == Brightness.dark
      ? Colors.white
      : Colors.black;
}

String phoneClock(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

/// 当天只显示时分，其余显示月日与时分。
String phoneTime(int millis, {DateTime? now}) {
  final time = DateTime.fromMillisecondsSinceEpoch(millis);
  final today = now ?? DateTime.now();
  if (time.year == today.year && time.month == today.month && time.day == today.day) {
    return phoneClock(time);
  }
  return '${time.month}月${time.day}日 ${phoneClock(time)}';
}

class PhoneAvatar extends StatelessWidget {
  const PhoneAvatar({
    super.key,
    required this.name,
    required this.palette,
    this.seed,
    this.online,
    this.size = 40,
  });

  final String name;
  final PhonePalette palette;
  final PhoneContactSeed? seed;
  final bool? online;
  final double size;

  @override
  Widget build(BuildContext context) {
    final custom = seed?.avatarColor;
    final background = custom == null ? palette.tokens.surfaceAlt : Color(custom);
    final foreground = custom == null ? palette.tokens.text : PhonePalette.onColor(background);
    final label = seed?.avatarLabel ?? (name.isEmpty ? '?' : String.fromCharCode(name.runes.first));
    final avatar = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        shape: BoxShape.circle,
        border: Border.all(color: palette.tokens.border),
      ),
      child: Text(
        label,
        style: TextStyle(color: foreground, fontWeight: FontWeight.w600, fontSize: size * 0.4),
      ),
    );
    return ExcludeSemantics(
      child: online == null
          ? avatar
          : Stack(
              clipBehavior: Clip.none,
              children: [
                avatar,
                PositionedDirectional(
                  end: 0,
                  bottom: 0,
                  child: Container(
                    width: size * 0.28,
                    height: size * 0.28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: online! ? const Color(0xFF34C759) : palette.tokens.muted,
                      border: Border.all(color: palette.tokens.surface, width: 2),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
