import 'package:material_ui/material_ui.dart';

/// Light-mode reference tokens. Use Theme.of(context).colorScheme for widgets
/// that need to follow the current brightness.
class YetanPalette {
  const YetanPalette._();

  static const Color accent = Color(0xFF4F5FA6);
  static const Color canvas = Color(0xFFF6F7FA);
  static const Color ink = Color(0xFF20242E);
  static const Color muted = Color(0xFF626A7A);
  static const Color line = Color(0xFFE1E4EB);
}

const _systemFontFallback = <String>[
  'PingFang SC',
  'Hiragino Sans GB',
  'Microsoft YaHei',
  'Noto Sans CJK SC',
  'Noto Sans SC',
  'sans-serif',
];

/// A quiet, reading-first Material theme using only locally available fonts.
ThemeData buildYetanTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final canvas = isDark ? const Color(0xFF14171D) : YetanPalette.canvas;
  final surface = isDark ? const Color(0xFF1B1F27) : const Color(0xFFFFFFFF);
  final ink = isDark ? const Color(0xFFE7EAF0) : YetanPalette.ink;
  final muted = isDark ? const Color(0xFFADB5C4) : YetanPalette.muted;
  final line = isDark ? const Color(0xFF343B47) : YetanPalette.line;
  final accent = isDark ? const Color(0xFFB0BCFF) : YetanPalette.accent;
  final onAccent = isDark ? const Color(0xFF1A2450) : const Color(0xFFFFFFFF);
  final accentContainer = isDark
      ? const Color(0xFF262E48)
      : const Color(0xFFEBEEF8);
  final lowSurface = isDark ? const Color(0xFF1D222B) : const Color(0xFFF4F5F8);

  // Explicit neutral surfaces keep seed tint out of the reading area.
  // Secondary roles are neutral; tertiary roles reuse the indigo accent.
  final scheme = ColorScheme.fromSeed(
    seedColor: YetanPalette.accent,
    brightness: brightness,
    primary: accent,
    onPrimary: onAccent,
    primaryContainer: accentContainer,
    onPrimaryContainer: accent,
    primaryFixed: const Color(0xFFE0E5FF),
    primaryFixedDim: const Color(0xFFB0BCFF),
    onPrimaryFixed: const Color(0xFF1A2450),
    onPrimaryFixedVariant: YetanPalette.accent,
    secondary: muted,
    onSecondary: canvas,
    secondaryContainer: lowSurface,
    onSecondaryContainer: ink,
    secondaryFixed: const Color(0xFFE1E4EB),
    secondaryFixedDim: const Color(0xFFC6CCD7),
    onSecondaryFixed: YetanPalette.ink,
    onSecondaryFixedVariant: const Color(0xFF444C5C),
    tertiary: accent,
    onTertiary: onAccent,
    tertiaryContainer: accentContainer,
    onTertiaryContainer: accent,
    tertiaryFixed: const Color(0xFFE0E5FF),
    tertiaryFixedDim: const Color(0xFFB0BCFF),
    onTertiaryFixed: const Color(0xFF1A2450),
    onTertiaryFixedVariant: YetanPalette.accent,
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceDim: canvas,
    surfaceBright: isDark ? const Color(0xFF343B47) : surface,
    surfaceContainerLowest: isDark ? const Color(0xFF101318) : surface,
    surfaceContainerLow: lowSurface,
    surfaceContainer: isDark
        ? const Color(0xFF232934)
        : const Color(0xFFEFF1F5),
    surfaceContainerHigh: isDark
        ? const Color(0xFF2B323E)
        : const Color(0xFFE9ECF2),
    surfaceContainerHighest: isDark
        ? const Color(0xFF343B47)
        : const Color(0xFFE1E5EC),
    outline: isDark ? const Color(0xFF747F91) : const Color(0xFF8992A3),
    outlineVariant: line,
    inverseSurface: isDark ? const Color(0xFFE7EAF0) : const Color(0xFF272D38),
    onInverseSurface: isDark ? YetanPalette.ink : const Color(0xFFF3F5F9),
    inversePrimary: isDark ? YetanPalette.accent : const Color(0xFFB0BCFF),
    surfaceTint: Colors.transparent,
  );
  final textTheme = _readingTextTheme.apply(
    bodyColor: ink,
    displayColor: ink,
    fontFamilyFallback: _systemFontFallback,
  );
  const controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(12)),
  );
  const buttonStyle = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(64, 48)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    ),
    shape: WidgetStatePropertyAll(controlShape),
    elevation: WidgetStatePropertyAll(0),
    surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
    animationDuration: Duration(milliseconds: 140),
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: const BorderRadius.all(Radius.circular(12)),
    borderSide: BorderSide(color: scheme.outline),
  );

  Color navigationColor(Set<WidgetState> states) {
    if (states.contains(WidgetState.disabled)) {
      return ink.withValues(alpha: 0.38);
    }
    return states.contains(WidgetState.selected) ? accent : muted;
  }

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: canvas,
    canvasColor: canvas,
    cardColor: surface,
    dividerColor: line,
    hintColor: muted,
    disabledColor: ink.withValues(alpha: 0.38),
    hoverColor: ink.withValues(alpha: 0.04),
    focusColor: accent.withValues(alpha: 0.12),
    splashFactory: InkRipple.splashFactory,
    applyElevationOverlayColor: false,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: VisualDensity.standard,
    // Keep the platform's Latin font and let installed CJK fonts fall back.
    fontFamilyFallback: _systemFontFallback,
    textTheme: textTheme,
    iconTheme: IconThemeData(color: muted, size: 22),
    appBarTheme: AppBarThemeData(
      backgroundColor: canvas,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleSpacing: 24,
      titleTextStyle: textTheme.titleLarge,
      iconTheme: IconThemeData(color: ink, size: 24),
    ),
    filledButtonTheme: const FilledButtonThemeData(style: buttonStyle),
    elevatedButtonTheme: const ElevatedButtonThemeData(style: buttonStyle),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttonStyle.copyWith(
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return BorderSide(color: line);
          }
          return BorderSide(
            color: states.contains(WidgetState.focused)
                ? accent
                : scheme.outline,
          );
        }),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: buttonStyle.copyWith(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        iconSize: 22,
        shape: controlShape,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: accent,
      foregroundColor: onAccent,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      shape: controlShape,
      extendedTextStyle: textTheme.labelLarge,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      hintStyle: textTheme.bodyMedium?.copyWith(color: muted),
      labelStyle: textTheme.bodyMedium?.copyWith(color: muted),
      helperStyle: textTheme.bodySmall?.copyWith(color: muted),
      errorStyle: textTheme.bodySmall?.copyWith(color: scheme.error),
      errorMaxLines: 3,
      prefixIconColor: muted,
      suffixIconColor: muted,
      border: inputBorder,
      enabledBorder: inputBorder,
      disabledBorder: inputBorder.copyWith(borderSide: BorderSide(color: line)),
      focusedBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: accent, width: 2),
      ),
      errorBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: scheme.error, width: 2),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: accent,
      selectionColor: accent.withValues(alpha: isDark ? 0.28 : 0.18),
      selectionHandleColor: accent,
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        side: BorderSide(color: line),
      ),
    ),
    dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      iconColor: muted,
      textColor: ink,
      selectedColor: accent,
      selectedTileColor: accentContainer,
      shape: controlShape,
      titleTextStyle: textTheme.titleMedium,
      subtitleTextStyle: textTheme.bodyMedium?.copyWith(color: muted),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      indicatorColor: accentContainer,
      indicatorShape: controlShape,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(color: navigationColor(states), size: 24),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => textTheme.labelMedium!.copyWith(
          color: navigationColor(states),
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w500,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface,
      elevation: 0,
      useIndicator: true,
      indicatorColor: accentContainer,
      indicatorShape: controlShape,
      selectedIconTheme: IconThemeData(color: accent, size: 24),
      unselectedIconTheme: IconThemeData(color: muted, size: 24),
      selectedLabelTextStyle: textTheme.labelMedium?.copyWith(color: accent),
      unselectedLabelTextStyle: textTheme.labelMedium?.copyWith(color: muted),
    ),
    bottomNavigationBarTheme: BottomNavigationBarThemeData(
      backgroundColor: surface,
      elevation: 0,
      selectedItemColor: accent,
      unselectedItemColor: muted,
      selectedLabelStyle: textTheme.labelMedium,
      unselectedLabelStyle: textTheme.labelMedium,
      showSelectedLabels: true,
      showUnselectedLabels: true,
      type: BottomNavigationBarType.fixed,
    ),
    tabBarTheme: TabBarThemeData(
      indicatorColor: accent,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: line,
      labelColor: accent,
      unselectedLabelColor: muted,
      labelStyle: textTheme.labelLarge,
      unselectedLabelStyle: textTheme.labelLarge,
    ),
  );
}

const _readingTextTheme = TextTheme(
  displayLarge: TextStyle(
    fontSize: 40,
    height: 1.2,
    fontWeight: FontWeight.w600,
  ),
  displayMedium: TextStyle(
    fontSize: 36,
    height: 1.25,
    fontWeight: FontWeight.w600,
  ),
  displaySmall: TextStyle(
    fontSize: 32,
    height: 1.3,
    fontWeight: FontWeight.w600,
  ),
  headlineLarge: TextStyle(
    fontSize: 28,
    height: 1.35,
    fontWeight: FontWeight.w600,
  ),
  headlineMedium: TextStyle(
    fontSize: 24,
    height: 1.4,
    fontWeight: FontWeight.w600,
  ),
  headlineSmall: TextStyle(
    fontSize: 22,
    height: 1.4,
    fontWeight: FontWeight.w600,
  ),
  titleLarge: TextStyle(fontSize: 20, height: 1.4, fontWeight: FontWeight.w600),
  titleMedium: TextStyle(
    fontSize: 17,
    height: 1.5,
    fontWeight: FontWeight.w600,
  ),
  titleSmall: TextStyle(fontSize: 15, height: 1.5, fontWeight: FontWeight.w600),
  bodyLarge: TextStyle(fontSize: 17, height: 1.7, letterSpacing: 0),
  bodyMedium: TextStyle(fontSize: 15, height: 1.6, letterSpacing: 0),
  bodySmall: TextStyle(fontSize: 13, height: 1.5, letterSpacing: 0),
  labelLarge: TextStyle(
    fontSize: 14,
    height: 1.4,
    fontWeight: FontWeight.w600,
    letterSpacing: 0,
  ),
  labelMedium: TextStyle(
    fontSize: 13,
    height: 1.4,
    fontWeight: FontWeight.w500,
    letterSpacing: 0,
  ),
  labelSmall: TextStyle(
    fontSize: 12,
    height: 1.4,
    fontWeight: FontWeight.w500,
    letterSpacing: 0,
  ),
);
