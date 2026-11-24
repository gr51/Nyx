// 定义外观预览背景预设，并绘制带暗化与模糊效果的背景层。
import 'dart:ui' show ImageFilter, TileMode;

import 'package:material_ui/material_ui.dart';

enum PreviewBackground {
  plain('纯色无图', null),
  mist(
    '靛青夜雾',
    LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFF3A5370), Color(0xFF18273A), Color(0xFF0B111A)],
      stops: [0, 0.52, 1],
    ),
  ),
  paper(
    '宣纸肌理',
    LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFFF5F0E6), Color(0xFFE7DBCA)],
    ),
  );

  const PreviewBackground(this.label, this.gradient);
  final String label;
  final Gradient? gradient;
}

class PreviewBackdrop extends StatelessWidget {
  const PreviewBackdrop({
    super.key,
    required this.baseColor,
    required this.background,
    required this.dim,
    required this.blur,
  });
  final Color baseColor;
  final PreviewBackground background;
  final double dim;
  final double blur;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      ImageFiltered(
        enabled: blur > 0 && background.gradient != null,
        imageFilter: ImageFilter.blur(
          sigmaX: blur,
          sigmaY: blur,
          tileMode: TileMode.clamp,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: baseColor,
            gradient: background.gradient,
          ),
        ),
      ),
      if (dim > 0) ColoredBox(color: Colors.black.withValues(alpha: dim / 100)),
    ],
  );
}
