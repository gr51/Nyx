// 将应用主题令牌映射为 Material 组件样式与阅读字体配置。
import 'package:material_ui/material_ui.dart';

import 'nyx_theme.dart';

const _systemFontFallback = <String>[
  'PingFang SC',
  'Hiragino Sans GB',
  'Microsoft YaHei',
  'Noto Sans CJK SC',
  'Noto Sans SC',
  'sans-serif',
];

/// Material components mapped directly to the supplied Nyx theme tokens.
ThemeData buildNyxTheme(NyxTheme nyx) {
  final brightness = nyx.brightness;
  final isDark = brightness == Brightness.dark;
  final surfaceLow = Color.lerp(
    nyx.surface,
    nyx.surfaceAlt,
    isDark ? 0.28 : 0.35,
  )!;
  final surfaceMid = Color.lerp(
    nyx.surface,
    nyx.surfaceAlt,
    isDark ? 0.55 : 0.65,
  )!;
  final surfaceHigh = nyx.surfaceAlt;
  final surfaceHighest = Color.lerp(
    nyx.surfaceAlt,
    nyx.border,
    isDark ? 0.55 : 0.45,
  )!;
  final inputStroke = Color.lerp(nyx.border, nyx.text, isDark ? 0.16 : 0.22)!;
  final inputFill = Color.lerp(
    nyx.surface,
    nyx.surfaceAlt,
    isDark ? 0.62 : 0.68,
  )!;
  final scheme = ColorScheme.fromSeed(
    seedColor: nyx.accent,
    brightness: brightness,
    primary: nyx.accent,
    onPrimary: nyx.accentText,
    primaryContainer: nyx.surfaceAlt,
    onPrimaryContainer: nyx.text,
    secondary: nyx.muted,
    onSecondary: nyx.bg,
    secondaryContainer: nyx.surfaceAlt,
    onSecondaryContainer: nyx.text,
    surface: nyx.surface,
    onSurface: nyx.text,
    onSurfaceVariant: nyx.muted,
    surfaceContainerLowest: isDark ? nyx.bg : nyx.surface,
    surfaceContainerLow: surfaceLow,
    surfaceContainer: surfaceMid,
    surfaceContainerHigh: surfaceHigh,
    surfaceContainerHighest: surfaceHighest,
    outline: inputStroke,
    outlineVariant: nyx.border,
    surfaceTint: Colors.transparent,
  );
  final textTheme = _readingTextTheme.apply(
    bodyColor: nyx.text,
    displayColor: nyx.text,
    fontFamilyFallback: _systemFontFallback,
  );
  const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(12)),
  );
  const buttonStyle = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(64, 44)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    ),
    shape: WidgetStatePropertyAll(shape),
    elevation: WidgetStatePropertyAll(0),
    surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
    animationDuration: Duration(milliseconds: 140),
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: const BorderRadius.all(Radius.circular(12)),
    borderSide: BorderSide(color: inputStroke, width: 0.75),
  );

  final menuShadow = nyx.text.withValues(alpha: isDark ? 0.36 : 0.06);
  final menuShape = RoundedRectangleBorder(
    borderRadius: const BorderRadius.all(Radius.circular(14)),
    side: BorderSide(color: nyx.border.withValues(alpha: 0.75), width: 0.7),
  );
  final menuStyle = MenuStyle(
    backgroundColor: WidgetStatePropertyAll(nyx.surface),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    elevation: const WidgetStatePropertyAll(4),
    shadowColor: WidgetStatePropertyAll(menuShadow),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
    shape: WidgetStatePropertyAll(menuShape),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: nyx.bg,
    canvasColor: nyx.surface,
    drawerTheme: DrawerThemeData(
      backgroundColor: nyx.bg,
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: nyx.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: menuShadow,
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      shape: menuShape,
      textStyle: textTheme.bodyMedium?.copyWith(color: nyx.text),
      labelTextStyle: WidgetStatePropertyAll(
        textTheme.bodyMedium?.copyWith(color: nyx.text),
      ),
    ),
    menuTheme: MenuThemeData(style: menuStyle),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: menuStyle,
      textStyle: textTheme.bodyMedium?.copyWith(color: nyx.text),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: nyx.surface,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: nyx.text),
      actionTextColor: nyx.accent,
      closeIconColor: nyx.muted,
      elevation: 6,
      behavior: SnackBarBehavior.floating,
      shape: menuShape,
    ),
    cardColor: nyx.surface,
    dividerColor: nyx.border,
    hintColor: nyx.muted,
    disabledColor: nyx.muted.withValues(alpha: 0.38),
    hoverColor: nyx.text.withValues(alpha: 0.04),
    focusColor: nyx.accent.withValues(alpha: 0.12),
    splashFactory: nyx.smoothPriority
        ? NoSplash.splashFactory
        : InkRipple.splashFactory,
    pageTransitionsTheme: nyx.smoothPriority
        ? const PageTransitionsTheme(
            builders: {
              TargetPlatform.android: _NoPageTransitionsBuilder(),
              TargetPlatform.iOS: _NoPageTransitionsBuilder(),
              TargetPlatform.linux: _NoPageTransitionsBuilder(),
              TargetPlatform.macOS: _NoPageTransitionsBuilder(),
              TargetPlatform.windows: _NoPageTransitionsBuilder(),
              TargetPlatform.fuchsia: _NoPageTransitionsBuilder(),
            },
          )
        : const PageTransitionsTheme(
            builders: {
              TargetPlatform.android: _NyxSlidePageTransitionsBuilder(),
              TargetPlatform.iOS: _NyxSlidePageTransitionsBuilder(),
              TargetPlatform.linux: _NyxSlidePageTransitionsBuilder(),
              TargetPlatform.macOS: _NyxSlidePageTransitionsBuilder(),
              TargetPlatform.windows: _NyxSlidePageTransitionsBuilder(),
              TargetPlatform.fuchsia: _NyxSlidePageTransitionsBuilder(),
            },
          ),
    applyElevationOverlayColor: false,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    fontFamilyFallback: _systemFontFallback,
    textTheme: textTheme,
    iconTheme: IconThemeData(color: nyx.muted, size: 22),
    appBarTheme: AppBarThemeData(
      backgroundColor: nyx.bg,
      foregroundColor: nyx.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      toolbarHeight: 46,
      centerTitle: true,
      titleSpacing: 16,
      titleTextStyle: textTheme.titleSmall?.copyWith(
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
      ),
      iconTheme: IconThemeData(color: nyx.text, size: 20),
    ),
    filledButtonTheme: const FilledButtonThemeData(style: buttonStyle),
    elevatedButtonTheme: const ElevatedButtonThemeData(style: buttonStyle),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttonStyle.copyWith(
        side: WidgetStatePropertyAll(
          BorderSide(color: nyx.border.withValues(alpha: 0.65), width: 0.8),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: buttonStyle.copyWith(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(44, 44),
        iconSize: 21,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(11)),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: inputFill,
      hoverColor: nyx.surfaceAlt,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      hintStyle: textTheme.bodyMedium?.copyWith(
        color: nyx.muted.withValues(alpha: 0.82),
      ),
      labelStyle: textTheme.bodyMedium?.copyWith(color: nyx.muted),
      floatingLabelStyle: textTheme.labelMedium?.copyWith(
        color: nyx.accent,
        fontWeight: FontWeight.w600,
      ),
      border: inputBorder,
      enabledBorder: inputBorder,
      disabledBorder: inputBorder.copyWith(
        borderSide: BorderSide(
          color: nyx.border.withValues(alpha: 0.45),
          width: 0.75,
        ),
      ),
      focusedBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: nyx.accent, width: 1.5),
      ),
      errorBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: scheme.error, width: 1),
      ),
      focusedErrorBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: scheme.error, width: 1.5),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: nyx.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shadowColor: menuShadow,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(18)),
        side: BorderSide(
          color: nyx.border.withValues(alpha: 0.65),
          width: 0.75,
        ),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: nyx.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      dragHandleColor: nyx.muted.withValues(alpha: 0.35),
      dragHandleSize: const Size(36, 4),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: nyx.accent,
      selectionColor: nyx.accent.withValues(alpha: 0.18),
      selectionHandleColor: nyx.accent,
    ),
    cardTheme: CardThemeData(
      color: nyx.surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        side: BorderSide(
          color: nyx.border.withValues(alpha: isDark ? 0.75 : 0.85),
          width: 0.75,
        ),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: nyx.border.withValues(alpha: 0.45),
      thickness: 0.6,
      space: 1,
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      iconColor: nyx.muted,
      textColor: nyx.text,
      selectedColor: nyx.accent,
      selectedTileColor: nyx.surfaceAlt,
      shape: shape,
      titleTextStyle: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w500),
      subtitleTextStyle: textTheme.bodyMedium?.copyWith(color: nyx.muted),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: const Border(),
      collapsedShape: const Border(),
      iconColor: nyx.muted,
      collapsedIconColor: nyx.muted,
      textColor: nyx.text,
      collapsedTextColor: nyx.text,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: nyx.surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      indicatorColor: nyx.surfaceAlt,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
    extensions: [nyx],
  );
}

const _readingTextTheme = TextTheme(
  displayLarge: TextStyle(
    fontSize: 32,
    height: 1.2,
    fontWeight: FontWeight.w600,
  ),
  displayMedium: TextStyle(
    fontSize: 28,
    height: 1.25,
    fontWeight: FontWeight.w600,
  ),
  displaySmall: TextStyle(
    fontSize: 24,
    height: 1.3,
    fontWeight: FontWeight.w600,
  ),
  headlineLarge: TextStyle(
    fontSize: 22,
    height: 1.32,
    fontWeight: FontWeight.w600,
  ),
  headlineMedium: TextStyle(
    fontSize: 20,
    height: 1.35,
    fontWeight: FontWeight.w600,
  ),
  headlineSmall: TextStyle(
    fontSize: 18,
    height: 1.38,
    fontWeight: FontWeight.w600,
  ),
  titleLarge: TextStyle(fontSize: 17, height: 1.38, fontWeight: FontWeight.w600),
  titleMedium: TextStyle(
    fontSize: 15,
    height: 1.42,
    fontWeight: FontWeight.w600,
  ),
  titleSmall: TextStyle(fontSize: 13.5, height: 1.42, fontWeight: FontWeight.w600),
  bodyLarge: TextStyle(fontSize: 14.5, height: 1.6),
  bodyMedium: TextStyle(fontSize: 13, height: 1.45),
  bodySmall: TextStyle(fontSize: 11.5, height: 1.45),
  labelLarge: TextStyle(fontSize: 13, height: 1.35, fontWeight: FontWeight.w600),
  labelMedium: TextStyle(
    fontSize: 11.5,
    height: 1.35,
    fontWeight: FontWeight.w500,
  ),
  labelSmall: TextStyle(fontSize: 10, height: 1.35, fontWeight: FontWeight.w500),
);

/// 轻量 GPU 水平滑入过渡，避免 Material 3 默认缩放快照带来的卡顿与闪动。
class _NyxSlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const _NyxSlidePageTransitionsBuilder();

  static final _primaryTween = Tween<Offset>(
    begin: const Offset(1.0, 0.0),
    end: Offset.zero,
  );
  static final _secondaryTween = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-0.22, 0.0),
  );

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      return child;
    }
    final primary = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final secondary = CurvedAnimation(
      parent: secondaryAnimation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return SlideTransition(
      position: _secondaryTween.animate(secondary),
      child: SlideTransition(
        position: _primaryTween.animate(primary),
        child: child,
      ),
    );
  }
}

/// 流畅优先模式下跳过路由过渡动画，直接呈现目标页面。
class _NoPageTransitionsBuilder extends PageTransitionsBuilder {
  const _NoPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}
