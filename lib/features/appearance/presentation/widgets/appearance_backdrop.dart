// 让聊天与预览共享背景预设、阅读遮罩、暗化及模糊绘制。
import 'dart:ui' show ImageFilter, TileMode;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../domain/models/appearance_defaults.dart';
import 'background_image_builder.dart';
import 'background_image_scope.dart';

extension AppearanceBackgroundPresentation on AppearanceBackground {
  String get label => switch (this) {
    AppearanceBackground.plain => '纯色无图',
    AppearanceBackground.mist => '靛青夜雾',
    AppearanceBackground.paper => '宣纸肌理',
  };
  Gradient? get gradient => switch (this) {
    AppearanceBackground.plain => null,
    AppearanceBackground.mist => const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFF3A5370), Color(0xFF18273A), Color(0xFF0B111A)],
      stops: [0, 0.52, 1],
    ),
    AppearanceBackground.paper => const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFFF5F0E6), Color(0xFFE7DBCA)],
    ),
  };
}

class AppearanceBackdrop extends StatelessWidget {
  const AppearanceBackdrop({super.key, this.fallback});
  final Widget? fallback;
  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    return ExcludeSemantics(
      child: IgnorePointer(
        child: ClipRect(
          child: BackgroundImageBuilder(
            selection: BackgroundImageSelectionScope.maybeOf(context),
            builder: (context, image, unavailable) => CanvasBackdrop(
              baseColor: nyx.bg,
              background: nyx.background,
              dim: nyx.backgroundDim,
              blur: nyx.backgroundBlur,
              softenForReading: nyx.layoutMode == NyxLayoutMode.novel,
              fallback: fallback,
              image: image,
            ),
          ),
        ),
      ),
    );
  }
}

class CanvasBackdrop extends StatelessWidget {
  const CanvasBackdrop({
    super.key,
    required this.baseColor,
    required this.background,
    required this.dim,
    required this.blur,
    this.softenForReading = false,
    this.image,
    this.fallback,
  });
  final Color baseColor;
  final AppearanceBackground background;
  final double dim;
  final double blur;
  final bool softenForReading;
  final ImageProvider? image;
  final Widget? fallback;
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      ImageFiltered(
        enabled: blur > 0,
        imageFilter: ImageFilter.blur(
          sigmaX: blur,
          sigmaY: blur,
          tileMode: TileMode.clamp,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            background == AppearanceBackground.plain && fallback != null
                ? fallback!
                : DecoratedBox(
                    decoration: BoxDecoration(
                      color: baseColor,
                      gradient: background.gradient,
                    ),
                  ),
            if (image case final provider?)
              Image(
                image: provider,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) =>
                    const SizedBox.shrink(),
              ),
          ],
        ),
      ),
      if (softenForReading &&
          (background != AppearanceBackground.plain || image != null))
        ColoredBox(color: baseColor.withValues(alpha: 0.84)),
      if (dim > 0) ColoredBox(color: Colors.black.withValues(alpha: dim / 100)),
    ],
  );
}
