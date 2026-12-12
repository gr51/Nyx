// 定义跨功能的主题令牌、阅读布局和字号，供共享组件从当前主题读取。
import 'package:material_ui/material_ui.dart';

enum NyxLayoutMode { bubble, novel, galgame }

const nyxDefaultReadingSize = 13.5;
const nyxMinReadingSize = 11.5;
const nyxMaxReadingSize = 19.0;
const nyxReadingSizeStep = 0.5;

enum NyxThemePresetId { paperInk, darkStar, parchment, indigoMist }

/// 共享组件所需的外观契约，不依赖全局或会话的外观设置模型。
abstract interface class NyxSurfaceTokens {
  static const defaultBlurSigma = 10.0;

  Brightness get brightness;
  Color get bg;
  Color get surface;
  Color get surfaceAlt;
  Color get text;
  Color get muted;
  Color get border;
  Color get accent;
  Color get accentText;
  double get blurSigma;

  static NyxSurfaceTokens of(ThemeData theme) {
    // 现有主题扩展按原有类型注册，组件层只读取共享令牌契约。
    for (final extension in theme.extensions.values) {
      if (extension case final NyxSurfaceTokens tokens) return tokens;
    }
    return theme.brightness == Brightness.dark
        ? NyxBasePalette.darkStar
        : NyxBasePalette.paperInk;
  }
}

/// 默认昼夜配色同时供应用预设与未安装自定义主题的共享组件使用。
final class NyxBasePalette implements NyxSurfaceTokens {
  static const successLight = Color(0xFF10B981);
  static const successDark = Color(0xFF34D399);

  static Color successFor(Brightness brightness) =>
      brightness == Brightness.dark ? successDark : successLight;

  static const paperInk = NyxBasePalette._(
    brightness: Brightness.light,
    bg: paperInkBg,
    surface: paperInkSurface,
    surfaceAlt: paperInkSurfaceAlt,
    text: paperInkText,
    muted: paperInkMuted,
    border: paperInkBorder,
    accent: paperInkAccent,
    accentText: paperInkAccentText,
  );
  static const darkStar = NyxBasePalette._(
    brightness: Brightness.dark,
    bg: darkStarBg,
    surface: darkStarSurface,
    surfaceAlt: darkStarSurfaceAlt,
    text: darkStarText,
    muted: darkStarMuted,
    border: darkStarBorder,
    accent: darkStarAccent,
    accentText: darkStarAccentText,
  );

  static const paperInkBg = Color(0xFFF5F8F7);
  static const paperInkSurface = Color(0xFFFFFFFF);
  static const paperInkSurfaceAlt = Color(0xFFEAF0EE);
  static const paperInkText = Color(0xFF13201F);
  static const paperInkMuted = Color(0xFF637573);
  static const paperInkBorder = Color(0xFFDFEAE7);
  static const paperInkAccent = Color(0xFF1F6B66);
  static const paperInkAccentText = Color(0xFFFFFFFF);

  static const darkStarBg = Color(0xFF0C1212);
  static const darkStarSurface = Color(0xFF141D1D);
  static const darkStarSurfaceAlt = Color(0xFF1C2828);
  static const darkStarText = Color(0xFFEDF4F3);
  static const darkStarMuted = Color(0xFF849B98);
  static const darkStarBorder = Color(0xFF233332);
  static const darkStarAccent = Color(0xFF63C2B8);
  static const darkStarAccentText = Color(0xFF0C1212);

  const NyxBasePalette._({
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.text,
    required this.muted,
    required this.border,
    required this.accent,
    required this.accentText,
  });

  @override
  final Brightness brightness;
  @override
  final Color bg;
  @override
  final Color surface;
  @override
  final Color surfaceAlt;
  @override
  final Color text;
  @override
  final Color muted;
  @override
  final Color border;
  @override
  final Color accent;
  @override
  final Color accentText;
  @override
  double get blurSigma => NyxSurfaceTokens.defaultBlurSigma;
}
