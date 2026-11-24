// 渲染视觉小说背景与立绘，缺少素材时使用应用主题场景。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

class GalgameScene extends StatelessWidget {
  const GalgameScene({super.key, this.background, this.sprite});

  final ImageProvider? background;
  final ImageProvider? sprite;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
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
            if (background case final scene?)
              Image(
                image: scene,
                fit: BoxFit.cover,
                errorBuilder: _unavailable,
              ),
            Positioned.fill(
              bottom: math.min(120.0, constraints.maxHeight / 3),
              child: AnimatedSwitcher(
                duration:
                    MediaQuery.disableAnimationsOf(context) ||
                        MediaQuery.accessibleNavigationOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 280),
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
