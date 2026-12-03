// 让舞台背景保持全幅绘制，仅将共享立绘渲染约束在页头和系统安全区内。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/galgame_scene.dart' as shared;

export 'package:nyx/core/widgets/galgame_scene.dart'
    show GalgameSceneBackground;

class GalgameScene extends StatelessWidget {
  const GalgameScene({
    super.key,
    this.background,
    this.sprite,
    this.backdrop,
    this.topInset = 0,
  });

  final ImageProvider? background;
  final ImageProvider? sprite;
  final Widget? backdrop;
  final double topInset;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Stack(
      fit: StackFit.expand,
      children: [
        backdrop ?? shared.GalgameSceneBackground(background: background),
        SafeArea(
          child: Padding(
            padding: EdgeInsets.only(top: topInset),
            child: shared.GalgameScene(
              sprite: sprite,
              backdrop: const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    ),
  );
}
