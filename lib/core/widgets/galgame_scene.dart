// 渲染视觉小说背景与立绘，缺少素材时使用应用主题场景。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class GalgameScene extends StatelessWidget {
  const GalgameScene({super.key, this.background, this.sprite, this.backdrop});

  final Widget? backdrop;
  final ImageProvider? background;
  final ImageProvider? sprite;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            backdrop ?? GalgameSceneBackground(background: background),
            Positioned.fill(
              bottom: math.min(120.0, constraints.maxHeight / 3),
              child: AnimatedSwitcher(
                duration: NyxMotion.duration(
                  context,
                  const Duration(milliseconds: 280),
                ),
                child: switch (sprite) {
                  final image? => Image(
                    key: ValueKey(image),
                    image: image,
                    fit: BoxFit.contain,
                    alignment: Alignment.bottomCenter,
                    errorBuilder: _unavailable,
                  ),
                  null => const SizedBox.shrink(),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _unavailable(
    BuildContext context,
    Object error,
    StackTrace? stack,
  ) => const SizedBox.shrink();
}

// 仅绘制默认场景底图，外观层可包裹它施加遮罩和模糊。
class GalgameSceneBackground extends StatelessWidget {
  const GalgameSceneBackground({super.key, this.background});

  static const defaultAsset = 'assets/stage/nyx_stage_default.jpg';

  final ImageProvider? background;

  @override
  Widget build(BuildContext context) {
    final nyx = NyxSurfaceTokens.of(Theme.of(context));
    final image = background ?? const AssetImage(defaultAsset);
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [nyx.bg, nyx.surfaceAlt, nyx.bg],
            ),
          ),
        ),
        Image(
          image: image,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stack) => const SizedBox.shrink(),
        ),
      ],
    );
  }
}
