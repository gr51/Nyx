// 渲染视觉小说背景与立绘，缺少素材时以主题剧场柔光幕布承载立绘，避免默认底图与角色图硬叠冲突。
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, TileMode;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class GalgameScene extends StatelessWidget {
  const GalgameScene({
    super.key,
    this.background,
    this.sprite,
    this.backdrop,
    this.softenEdges = false,
  });

  final Widget? backdrop;
  final ImageProvider? background;
  final ImageProvider? sprite;

  /// 对话态柔化立绘底边与顶边过渡，使矩形角色图自然融入剧场暗场；赏图态保持原图完整呈现。
  final bool softenEdges;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            backdrop ?? GalgameSceneBackground(background: background),
            Positioned.fill(
              // 立绘默认顶对齐展示，避免被下方对话框与卡片面板遮挡；底边由渐隐遮罩平滑融合。
              bottom: softenEdges
                  ? math.min(96.0, constraints.maxHeight * 0.14)
                  : 0,
              child: Padding(
                padding: softenEdges
                    ? const EdgeInsets.fromLTRB(12, 4, 12, 0)
                    : const EdgeInsets.symmetric(horizontal: 8),
                child: AnimatedSwitcher(
                  duration: NyxMotion.duration(
                    context,
                    const Duration(milliseconds: 280),
                  ),
                  layoutBuilder: (currentChild, previousChildren) => Stack(
                    alignment: Alignment.topCenter,
                    children: [
                      ...previousChildren,
                      ?currentChild,
                    ],
                  ),
                  child: switch (sprite) {
                    final image? => _StageSprite(
                      key: ValueKey(image),
                      image: image,
                      softenEdges: softenEdges,
                    ),
                    null => const SizedBox.shrink(),
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StageSprite extends StatelessWidget {
  const _StageSprite({
    super.key,
    required this.image,
    required this.softenEdges,
  });

  final ImageProvider image;
  final bool softenEdges;

  @override
  Widget build(BuildContext context) {
    final picture = Image(
      image: image,
      fit: BoxFit.contain,
      alignment: Alignment.topCenter,
      errorBuilder: _unavailable,
    );
    if (!softenEdges) return picture;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0.0, 0.80, 1.0],
      ).createShader(bounds),
      child: picture,
    );
  }

  static Widget _unavailable(
    BuildContext context,
    Object error,
    StackTrace? stack,
  ) => const SizedBox.shrink();
}

// 绘制舞台场景底图：显式背景原样清晰展示，默认底图极度柔焦融入主题剧场氛围，不与角色图打架。
class GalgameSceneBackground extends StatelessWidget {
  const GalgameSceneBackground({super.key, this.background});

  static const defaultAsset = 'assets/stage/nyx_stage_default.jpg';

  final ImageProvider? background;

  @override
  Widget build(BuildContext context) {
    final nyx = NyxSurfaceTokens.of(Theme.of(context));
    final isDark = nyx.brightness == Brightness.dark;
    final custom = background;
    final baseGradient = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            nyx.bg,
            Color.lerp(nyx.bg, nyx.surfaceAlt, isDark ? 0.85 : 0.65)!,
            nyx.bg,
          ],
          stops: const [0.0, 0.48, 1.0],
        ),
      ),
    );
    if (custom != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          baseGradient,
          Image(
            image: custom,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            errorBuilder: (context, error, stack) => const SizedBox.shrink(),
          ),
        ],
      );
    }

    // 默认舞台底图仅作为极柔氛围肌理融入当前主题渐变，避免高细节插画与角色图硬叠。
    final defaultImage = Image(
      image: const AssetImage(defaultAsset),
      fit: BoxFit.cover,
      errorBuilder: (context, error, stack) => const SizedBox.shrink(),
    );
    final ambientTexture = nyx.blurSigma > 0
        ? ImageFiltered(
            imageFilter: ImageFilter.blur(
              sigmaX: 28,
              sigmaY: 28,
              tileMode: TileMode.clamp,
            ),
            child: Opacity(
              opacity: isDark ? 0.12 : 0.04,
              child: defaultImage,
            ),
          )
        : Opacity(
            opacity: isDark ? 0.05 : 0.02,
            child: defaultImage,
          );
    return Stack(
      fit: StackFit.expand,
      children: [
        baseGradient,
        ambientTexture,
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0, -0.35),
              radius: 1.05,
              colors: [
                nyx.accent.withValues(alpha: isDark ? 0.11 : 0.06),
                nyx.bg.withValues(alpha: isDark ? 0.25 : 0.55),
                nyx.bg.withValues(alpha: isDark ? 0.72 : 0.85),
              ],
              stops: const [0.0, 0.58, 1.0],
            ),
          ),
        ),
      ],
    );
  }
}
