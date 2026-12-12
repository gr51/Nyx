// 让聊天与预览共享背景预设、阅读遮罩、暗化及模糊绘制。
import 'dart:ui' show ImageFilter, TileMode;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

import '../../domain/models/appearance_defaults.dart';
import 'background_image_builder.dart';
import 'background_image_scope.dart';

extension AppearanceBackgroundPresentation on AppearanceBackground {
  String get label => switch (this) {
    AppearanceBackground.plain => '纯色无图',
    AppearanceBackground.mist => '靛青夜雾',
    AppearanceBackground.paper => '宣纸肌理',
  };
  String labelFor(BuildContext context) {
    final s = NyxStrings.of(context);
    return switch (this) {
      AppearanceBackground.plain => s.text('纯色无图', 'Solid'),
      AppearanceBackground.mist => s.text('靛青夜雾', 'Indigo Mist'),
      AppearanceBackground.paper => s.text('宣纸肌理', 'Paper Texture'),
    };
  }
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
    return RepaintBoundary(
      child: ExcludeSemantics(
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
  Widget build(BuildContext context) {
    final hasArtwork =
        image != null ||
        background != AppearanceBackground.plain ||
        fallback != null;
    final screenSize = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
    final targetWidth = (screenSize.width * dpr).round().clamp(360, 1440);
    final sizedImage = image == null
        ? null
        : ResizeImage.resizeIfNeeded(targetWidth, null, image!);
    final surface = Stack(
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
        if (sizedImage case final provider?)
          AnimatedSwitcher(
            duration: NyxMotion.duration(
              context,
              const Duration(milliseconds: 320),
            ),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: Image(
              key: ObjectKey(image),
              image: provider,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (context, error, stack) => const SizedBox.shrink(),
            ),
          ),
      ],
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        ImageFiltered(
          enabled: blur > 0 && hasArtwork,
          imageFilter: ImageFilter.blur(
            sigmaX: blur > 0 ? blur : 0.01,
            sigmaY: blur > 0 ? blur : 0.01,
            tileMode: TileMode.clamp,
          ),
          child: surface,
        ),
        if (softenForReading &&
            (background != AppearanceBackground.plain || image != null))
          ColoredBox(color: baseColor.withValues(alpha: 0.84)),
        if (dim > 0) ColoredBox(color: Colors.black.withValues(alpha: dim / 100)),
        // 轻微氛围暗角：纯色与有图背景下均赋予银幕/书页景深，成本仅为单层径向渐变。
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment.center,
              radius: 1.18,
              colors: [
                Colors.transparent,
                (baseColor.computeLuminance() < 0.5
                        ? Colors.black
                        : const Color(0xFF2C241B))
                    .withValues(alpha: hasArtwork ? 0.14 : 0.04),
              ],
              stops: const [0.68, 1.0],
            ),
          ),
        ),
      ],
    );
  }
}
