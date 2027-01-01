// 将应用外观适配为 Material 主题扩展，并保留共享主题令牌的旧导入路径。
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../core/theme/nyx_theme_tokens.dart';
import '../../features/appearance/domain/models/appearance_defaults.dart';

export '../../core/theme/nyx_theme_tokens.dart'
    show
        NyxLayoutMode,
        NyxThemePresetId,
        nyxDefaultReadingSize,
        nyxMinReadingSize,
        nyxMaxReadingSize,
        nyxReadingSizeStep;

/// Theme values from the supplied Nyx Dart prototype.
class NyxTheme extends ThemeExtension<NyxTheme> implements NyxSurfaceTokens {
  const NyxTheme({
    required this.presetId,
    required this.name,
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.text,
    required this.muted,
    required this.border,
    required this.accent,
    required this.accentText,
    required this.bubbleAi,
    required this.bubbleUser,
    required this.bubbleUserText,
    required this.quoteColor,
    required this.emColor,
    this.layoutMode = NyxLayoutMode.bubble,
    this.fontScale = 1,
    this.background = AppearanceBackground.plain,
    this.backgroundDim = 0.0,
    this.backgroundBlur = 0.0,
    this.bubbleRadius = 18,
    this.bubbleBlur = 0.0,
    this.bubbleMaxWidth = defaultBubbleMaxWidth,
    this.messageSpacing = 12.0,
    this.bubbleAlignment = BubbleAlignment.bySpeaker,
    this.showAvatar = true,
    this.showName = true,
    this.lineHeight,
    this.readingFont = ReadingFont.system,
    this.composerStyle = defaultComposerStyle,
    this.glassDegradeOnLowPerf = defaultGlassDegradeOnLowPerf,
    this.smoothPriority = defaultSmoothPriority,
    this.blurSigma = NyxSurfaceTokens.defaultBlurSigma,
    this.htmlPassthrough = true,
    this.customCss = '',
    this.customJs = '',
  });

  final NyxThemePresetId presetId;
  final String name;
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
  final Color bubbleAi;
  final Color bubbleUser;
  final Color bubbleUserText;
  final Color quoteColor;
  final Color emColor;
  final NyxLayoutMode layoutMode;
  final double fontScale;
  final AppearanceBackground background;
  final double backgroundDim;
  final double backgroundBlur;
  double get readingSize => fontScale * nyxDefaultReadingSize;

  final double bubbleRadius;
  final double bubbleBlur;
  final double bubbleMaxWidth;
  final double messageSpacing;
  final BubbleAlignment bubbleAlignment;
  final bool showAvatar;
  final bool showName;
  final double? lineHeight;
  final ReadingFont readingFont;
  final ComposerStyle composerStyle;
  final bool glassDegradeOnLowPerf;
  final bool smoothPriority;
  String? get readingFontFamily => switch (readingFont) {
    ReadingFont.system => null,
    ReadingFont.sansSerif => 'sans-serif',
    ReadingFont.serif => 'serif',
    ReadingFont.monospace => 'monospace',
  };
  @override
  final double blurSigma;
  final bool htmlPassthrough;
  final String customCss;
  final String customJs;

  static const paperInk = NyxTheme(
    presetId: NyxThemePresetId.paperInk,
    name: '晨雾青瓷',
    brightness: Brightness.light,
    bg: NyxBasePalette.paperInkBg,
    surface: NyxBasePalette.paperInkSurface,
    surfaceAlt: NyxBasePalette.paperInkSurfaceAlt,
    text: NyxBasePalette.paperInkText,
    muted: NyxBasePalette.paperInkMuted,
    border: NyxBasePalette.paperInkBorder,
    accent: NyxBasePalette.paperInkAccent,
    accentText: NyxBasePalette.paperInkAccentText,
    bubbleAi: Color(0xFFFFFFFF),
    bubbleUser: Color(0xFF1F6B66),
    bubbleUserText: Color(0xFFFFFFFF),
    quoteColor: Color(0xFF1A5955),
    emColor: Color(0xFF5A6E6C),
  );

  static const darkStar = NyxTheme(
    presetId: NyxThemePresetId.darkStar,
    name: '深潭青瓷',
    brightness: Brightness.dark,
    bg: NyxBasePalette.darkStarBg,
    surface: NyxBasePalette.darkStarSurface,
    surfaceAlt: NyxBasePalette.darkStarSurfaceAlt,
    text: NyxBasePalette.darkStarText,
    muted: NyxBasePalette.darkStarMuted,
    border: NyxBasePalette.darkStarBorder,
    accent: NyxBasePalette.darkStarAccent,
    accentText: NyxBasePalette.darkStarAccentText,
    bubbleAi: Color(0xFF141D1D),
    bubbleUser: Color(0xFF1D3B38),
    bubbleUserText: Color(0xFFEDF4F3),
    quoteColor: Color(0xFF8AD9D0),
    emColor: Color(0xFF8CA3A0),
  );

  static const parchment = NyxTheme(
    presetId: NyxThemePresetId.parchment,
    name: '旧纸典藏',
    brightness: Brightness.light,
    bg: Color(0xFFF4EFE6),
    surface: Color(0xFFFAF6EE),
    surfaceAlt: Color(0xFFEBE3D5),
    text: Color(0xFF2C241B),
    muted: Color(0xFF685B4E),
    border: Color(0xFFDFD5C5),
    accent: Color(0xFF3E3022),
    accentText: Color(0xFFFAF6EE),
    bubbleAi: Color(0xFFFAF6EE),
    bubbleUser: Color(0xFF3E3022),
    bubbleUserText: Color(0xFFFAF6EE),
    quoteColor: Color(0xFF5C3D1E),
    emColor: Color(0xFF685B4E),
  );

  static const indigoMist = NyxTheme(
    presetId: NyxThemePresetId.indigoMist,
    name: '靛青薄雾',
    brightness: Brightness.dark,
    bg: Color(0xFF0E151D),
    surface: Color(0xFF16202C),
    surfaceAlt: Color(0xFF1E2B3B),
    text: Color(0xFFE8F0F8),
    muted: Color(0xFF8CA0B5),
    border: Color(0xFF27384B),
    accent: Color(0xFFA9C8E8),
    accentText: Color(0xFF0E151D),
    bubbleAi: Color(0xFF16202C),
    bubbleUser: Color(0xFF243548),
    bubbleUserText: Color(0xFFE8F0F8),
    quoteColor: Color(0xFFC2DCF5),
    emColor: Color(0xFF91A7BD),
  );

  String labelFor([NyxStrings? s]) => switch (presetId) {
    NyxThemePresetId.paperInk =>
      s?.text('晨雾青瓷', 'Morning Mist Celadon') ?? '晨雾青瓷',
    NyxThemePresetId.darkStar =>
      s?.text('深潭青瓷', 'Deep Pool Celadon') ?? '深潭青瓷',
    NyxThemePresetId.parchment =>
      s?.text('旧纸典藏', 'Vintage Parchment') ?? '旧纸典藏',
    NyxThemePresetId.indigoMist =>
      s?.text('靛青薄雾', 'Indigo Mist') ?? '靛青薄雾',
  };

  static const allPresets = [paperInk, darkStar, parchment, indigoMist];

  @override
  NyxTheme copyWith({
    NyxThemePresetId? presetId,
    String? name,
    Brightness? brightness,
    Color? bg,
    Color? surface,
    Color? surfaceAlt,
    Color? text,
    Color? muted,
    Color? border,
    Color? accent,
    Color? accentText,
    Color? bubbleAi,
    Color? bubbleUser,
    Color? bubbleUserText,
    Color? quoteColor,
    Color? emColor,
    NyxLayoutMode? layoutMode,
    double? fontScale,
    AppearanceBackground? background,
    double? backgroundDim,
    double? backgroundBlur,
    double? bubbleRadius,
    double? bubbleBlur,
    double? bubbleMaxWidth,
    double? messageSpacing,
    BubbleAlignment? bubbleAlignment,
    bool? showAvatar,
    bool? showName,
    double? lineHeight,
    bool clearLineHeight = false,
    ReadingFont? readingFont,
    ComposerStyle? composerStyle,
    bool? glassDegradeOnLowPerf,
    bool? smoothPriority,
    double? blurSigma,
    bool? htmlPassthrough,
    String? customCss,
    String? customJs,
  }) => NyxTheme(
    presetId: presetId ?? this.presetId,
    name: name ?? this.name,
    brightness: brightness ?? this.brightness,
    bg: bg ?? this.bg,
    surface: surface ?? this.surface,
    surfaceAlt: surfaceAlt ?? this.surfaceAlt,
    text: text ?? this.text,
    muted: muted ?? this.muted,
    border: border ?? this.border,
    accent: accent ?? this.accent,
    accentText: accentText ?? this.accentText,
    bubbleAi: bubbleAi ?? this.bubbleAi,
    bubbleUser: bubbleUser ?? this.bubbleUser,
    bubbleUserText: bubbleUserText ?? this.bubbleUserText,
    quoteColor: quoteColor ?? this.quoteColor,
    emColor: emColor ?? this.emColor,
    layoutMode: layoutMode ?? this.layoutMode,
    fontScale: fontScale ?? this.fontScale,
    background: background ?? this.background,
    backgroundDim: backgroundDim ?? this.backgroundDim,
    backgroundBlur: backgroundBlur ?? this.backgroundBlur,
    bubbleRadius: bubbleRadius ?? this.bubbleRadius,
    bubbleBlur: bubbleBlur ?? this.bubbleBlur,
    bubbleMaxWidth: bubbleMaxWidth ?? this.bubbleMaxWidth,
    messageSpacing: messageSpacing ?? this.messageSpacing,
    bubbleAlignment: bubbleAlignment ?? this.bubbleAlignment,
    showAvatar: showAvatar ?? this.showAvatar,
    showName: showName ?? this.showName,
    lineHeight: clearLineHeight ? null : lineHeight ?? this.lineHeight,
    readingFont: readingFont ?? this.readingFont,
    composerStyle: composerStyle ?? this.composerStyle,
    glassDegradeOnLowPerf: glassDegradeOnLowPerf ?? this.glassDegradeOnLowPerf,
    smoothPriority: smoothPriority ?? this.smoothPriority,
    blurSigma: blurSigma ?? this.blurSigma,
    htmlPassthrough: htmlPassthrough ?? this.htmlPassthrough,
    customCss: customCss ?? this.customCss,
    customJs: customJs ?? this.customJs,
  );

  @override
  NyxTheme lerp(covariant NyxTheme? other, double t) {
    if (other == null) return this;
    return NyxTheme(
      presetId: t < 0.5 ? presetId : other.presetId,
      name: t < 0.5 ? name : other.name,
      brightness: t < 0.5 ? brightness : other.brightness,
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceAlt: Color.lerp(surfaceAlt, other.surfaceAlt, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      border: Color.lerp(border, other.border, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      bubbleAi: Color.lerp(bubbleAi, other.bubbleAi, t)!,
      bubbleUser: Color.lerp(bubbleUser, other.bubbleUser, t)!,
      bubbleUserText: Color.lerp(bubbleUserText, other.bubbleUserText, t)!,
      quoteColor: Color.lerp(quoteColor, other.quoteColor, t)!,
      emColor: Color.lerp(emColor, other.emColor, t)!,
      layoutMode: t < 0.5 ? layoutMode : other.layoutMode,
      fontScale: lerpDouble(fontScale, other.fontScale, t)!,
      background: t < 0.5 ? background : other.background,
      backgroundDim: lerpDouble(backgroundDim, other.backgroundDim, t)!,
      backgroundBlur: lerpDouble(backgroundBlur, other.backgroundBlur, t)!,
      bubbleRadius: lerpDouble(bubbleRadius, other.bubbleRadius, t)!,
      bubbleBlur: lerpDouble(bubbleBlur, other.bubbleBlur, t)!,
      bubbleMaxWidth: lerpDouble(bubbleMaxWidth, other.bubbleMaxWidth, t)!,
      messageSpacing: lerpDouble(messageSpacing, other.messageSpacing, t)!,
      bubbleAlignment: t < 0.5 ? bubbleAlignment : other.bubbleAlignment,
      showAvatar: t < 0.5 ? showAvatar : other.showAvatar,
      showName: t < 0.5 ? showName : other.showName,
      lineHeight: lineHeight == null || other.lineHeight == null
          ? (t < 0.5 ? lineHeight : other.lineHeight)
          : lerpDouble(lineHeight, other.lineHeight, t),
      readingFont: t < 0.5 ? readingFont : other.readingFont,
      composerStyle: t < 0.5 ? composerStyle : other.composerStyle,
      glassDegradeOnLowPerf: t < 0.5
          ? glassDegradeOnLowPerf
          : other.glassDegradeOnLowPerf,
      smoothPriority: t < 0.5 ? smoothPriority : other.smoothPriority,
      blurSigma: lerpDouble(blurSigma, other.blurSigma, t)!,
      htmlPassthrough: t < 0.5 ? htmlPassthrough : other.htmlPassthrough,
      customCss: t < 0.5 ? customCss : other.customCss,
      customJs: t < 0.5 ? customJs : other.customJs,
    );
  }
}

extension NyxThemeContext on BuildContext {
  NyxTheme get nyx {
    final theme = Theme.of(this);
    return theme.extension<NyxTheme>() ??
        (theme.brightness == Brightness.dark
            ? NyxTheme.darkStar
            : NyxTheme.paperInk);
  }
}
