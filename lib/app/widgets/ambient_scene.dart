// 绘制雨夜村落氛围背景，并按减少动态效果偏好控制天气动画。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// An original, painted rainy village, sized by [child]'s layout.
///
/// The quiet upper sky leaves room for light foreground content. No assets,
/// padding, or safe-area insets are imposed on the child.
class AmbientScene extends StatefulWidget {
  const AmbientScene({super.key, required this.child});

  // Kept in sync with Android's launch_background color resource.
  static const backgroundColor = Color(0xFF0C1628);

  final Widget child;

  @override
  State<AmbientScene> createState() => _AmbientSceneState();
}

class _AmbientSceneState extends State<AmbientScene>
    with SingleTickerProviderStateMixin {
  // A lit, composed frame with rain distributed across the edges, not a blank
  // first frame. Reduced motion always returns to this same composition.
  static const _stillFrame = 0.125;
  late final AnimationController _weather;

  @override
  void initState() {
    super.initState();
    _weather = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
      value: _stillFrame,
      animationBehavior: AnimationBehavior.preserve,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;

    if (reduceMotion) {
      _weather.stop();
      _weather.value = _stillFrame;
    } else if (!tickerEnabled) {
      _weather.stop();
    } else if (!_weather.isAnimating) {
      _weather.repeat();
    }
  }

  @override
  void dispose() {
    _weather.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              // Clip the artwork, not the content's shadows or focus rings.
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const RepaintBoundary(
                      child: CustomPaint(
                        painter: _LandscapePainter(),
                        isComplex: true,
                      ),
                    ),
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: _WeatherPainter(_weather),
                        willChange: _weather.isAnimating,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        // The controller notifies only the weather painter. Neither this child
        // nor the detailed, static landscape rebuilds/repaints on each tick.
        RepaintBoundary(child: widget.child),
      ],
    );
  }
}

const _warmLight = Color(0xFFE7BC82);
const _wetLight = Color(0xFF88A9B4);
const _cabins = <_Cabin>[
  _Cabin(x: 0.025, y: 0.704, width: 58, height: 30, roof: 17),
  _Cabin(x: 0.17, y: 0.72, width: 78, height: 42, roof: 25, windows: 2),
  _Cabin(x: 0.33, y: 0.708, width: 48, height: 28, roof: 17),
  _Cabin(x: 0.84, y: 0.676, width: 62, height: 35, roof: 21, windows: 1),
  _Cabin(x: 0.98, y: 0.697, width: 68, height: 38, roof: 22, windows: 1),
];

/// Terrain follows the viewport, while architectural details retain their
/// proportions on tall phones, short viewports, and wider Android displays.
class _SceneGeometry {
  _SceneGeometry(this.size)
    : unit = math.min(size.width / 420, size.height / 760);

  final Size size;
  final double unit;

  Offset at(double x, double y) => Offset(x * size.width, y * size.height);

  Path get river => Path()
    ..moveTo(size.width * 0.64, size.height * 0.63)
    ..cubicTo(
      size.width * 0.56,
      size.height * 0.68,
      size.width * 0.74,
      size.height * 0.72,
      size.width * 0.64,
      size.height * 0.77,
    )
    ..cubicTo(
      size.width * 0.53,
      size.height * 0.83,
      size.width * 0.37,
      size.height * 0.85,
      size.width * 0.29,
      size.height * 1.02,
    )
    ..lineTo(size.width * 0.72, size.height * 1.02)
    ..cubicTo(
      size.width * 0.63,
      size.height * 0.88,
      size.width * 0.83,
      size.height * 0.83,
      size.width * 0.77,
      size.height * 0.77,
    )
    ..cubicTo(
      size.width * 0.72,
      size.height * 0.71,
      size.width * 0.65,
      size.height * 0.68,
      size.width * 0.66,
      size.height * 0.63,
    )
    ..close();
}

class _Cabin {
  const _Cabin({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.roof,
    this.windows = 0,
  });

  final double x;
  final double y;
  final double width;
  final double height;
  final double roof;
  final int windows;

  Rect walls(_SceneGeometry scene) {
    final eave = scene.at(x, y);
    return Rect.fromLTWH(
      eave.dx - width * scene.unit / 2,
      eave.dy,
      width * scene.unit,
      height * scene.unit,
    );
  }

  Iterable<Rect> lights(_SceneGeometry scene) sync* {
    final body = walls(scene);
    for (var i = 0; i < windows; i++) {
      final fraction = windows == 1 ? 0.6 : 0.28 + i * 0.43;
      yield Rect.fromCenter(
        center: Offset(
          body.left + body.width * fraction,
          body.top + body.height * 0.46,
        ),
        width: body.width * 0.13,
        height: body.height * 0.28,
      );
    }
  }
}

class _LandscapePainter extends CustomPainter {
  const _LandscapePainter();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scene = _SceneGeometry(size);
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);

    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF0C1628),
            Color(0xFF1A3043),
            Color(0xFF304B55),
            Color(0xFF102731),
          ],
          stops: [0, 0.42, 0.7, 1],
        ).createShader(bounds),
    );
    _paintClouds(canvas, scene);
    _paintHills(canvas, scene);
    _paintRiver(canvas, scene);
    for (final cabin in _cabins) {
      _paintCabin(canvas, scene, cabin);
    }
    _paintForeground(canvas, scene);

    // A continuous, restrained veil keeps the central reading area quieter
    // than the wet banks and roofs. It is not a floating glow decoration.
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x2607101F),
            Color(0x3807101F),
            Color(0x1407101F),
            Color(0x0007101F),
            Color(0x55050F18),
          ],
          stops: [0, 0.36, 0.6, 0.79, 1],
        ).createShader(bounds),
    );
    canvas.restore();
  }

  void _paintClouds(Canvas canvas, _SceneGeometry scene) {
    final w = scene.size.width;
    final h = scene.size.height;
    for (var i = 0; i < 3; i++) {
      final y = h * (0.13 + i * 0.115);
      final cloud = Path()
        ..moveTo(-w * 0.1, y)
        ..cubicTo(w * 0.2, y - h * 0.06, w * 0.48, y + h * 0.06, w * 0.72, y)
        ..cubicTo(w * 0.9, y - h * 0.04, w, y - h * 0.02, w * 1.1, y)
        ..lineTo(w * 1.1, y + h * 0.065)
        ..cubicTo(
          w * 0.6,
          y + h * 0.025,
          w * 0.3,
          y + h * 0.08,
          -w * 0.1,
          y + h * 0.02,
        )
        ..close();
      canvas.drawPath(cloud, Paint()..color = const Color(0x075E7B8B));
    }
  }

  void _paintHills(Canvas canvas, _SceneGeometry scene) {
    final w = scene.size.width;
    final h = scene.size.height;
    final distant = Path()
      ..moveTo(-w * 0.04, h * 0.52)
      ..cubicTo(w * 0.1, h * 0.48, w * 0.16, h * 0.4, w * 0.3, h * 0.46)
      ..cubicTo(w * 0.43, h * 0.51, w * 0.49, h * 0.55, w * 0.63, h * 0.49)
      ..cubicTo(w * 0.79, h * 0.4, w * 0.87, h * 0.46, w * 1.04, h * 0.43)
      ..lineTo(w * 1.04, h)
      ..lineTo(-w * 0.04, h)
      ..close();
    canvas.drawPath(distant, Paint()..color = const Color(0xFF263F4E));

    final middle = Path()
      ..moveTo(-w * 0.04, h * 0.59)
      ..cubicTo(w * 0.16, h * 0.51, w * 0.25, h * 0.56, w * 0.44, h * 0.62)
      ..cubicTo(w * 0.6, h * 0.69, w * 0.78, h * 0.52, w * 1.04, h * 0.57)
      ..lineTo(w * 1.04, h)
      ..lineTo(-w * 0.04, h)
      ..close();
    canvas.drawPath(middle, Paint()..color = const Color(0xFF1C3540));

    // Low mist joins the layers rather than outlining every hill.
    final mistBounds = Rect.fromLTWH(0, h * 0.55, w, h * 0.18);
    canvas.drawRect(
      mistBounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x005D7A82), Color(0x145D7A82), Color(0x005D7A82)],
        ).createShader(mistBounds),
    );

    final bank = Path()
      ..moveTo(0, h * 0.72)
      ..cubicTo(w * 0.17, h * 0.65, w * 0.4, h * 0.78, w * 0.63, h * 0.65)
      ..cubicTo(w * 0.76, h * 0.62, w * 0.9, h * 0.67, w, h * 0.65)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(bank, Paint()..color = const Color(0xFF102B32));
  }

  void _paintRiver(Canvas canvas, _SceneGeometry scene) {
    final bounds = Offset.zero & scene.size;
    canvas.drawPath(
      scene.river,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xFF34505B), Color(0xFF294650), Color(0xFF172F3B)],
        ).createShader(bounds),
    );
    canvas.drawPath(
      scene.river,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = scene.unit * 1.2
        ..color = const Color(0x285C7C84),
    );

    // Broken, perspective-scaled glints describe a wet surface even when
    // animations are disabled. The animated layer adds only a gentle shimmer.
    canvas.save();
    canvas.clipPath(scene.river);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..color = const Color(0x194D737F);
    for (var i = 0; i < 34; i++) {
      final t = i / 33;
      final center = scene.at(
        0.65 + 0.08 * math.sin(t * math.pi * 1.7) - 0.08 * t,
        0.65 + t * 0.36,
      );
      final halfWidth = scene.size.width * (0.003 + t * t * 0.047);
      paint.strokeWidth = scene.unit * (0.5 + t * 1.2);
      canvas.drawLine(
        center.translate(-halfWidth, 0),
        center.translate(halfWidth, -scene.unit * 0.4),
        paint,
      );
    }
    canvas.restore();
  }

  void _paintCabin(Canvas canvas, _SceneGeometry scene, _Cabin cabin) {
    final body = cabin.walls(scene);
    final u = scene.unit;
    canvas.drawRect(body, Paint()..color = const Color(0xFF152B34));
    canvas.drawRect(
      Rect.fromLTWH(body.left, body.top, body.width * 0.43, body.height),
      Paint()..color = const Color(0xFF1B323B),
    );
    final peak = Offset(
      body.left + body.width * 0.42,
      body.top - cabin.roof * u,
    );
    canvas.drawRect(
      Rect.fromLTWH(
        body.right - 15 * u,
        peak.dy + 3 * u,
        5 * u,
        cabin.roof * u,
      ),
      Paint()..color = const Color(0xFF142A33),
    );
    final roof = Path()
      ..moveTo(body.left - 5 * u, body.top + 2 * u)
      ..lineTo(peak.dx, peak.dy)
      ..lineTo(body.right + 5 * u, body.top + 2 * u)
      ..close();
    canvas.drawPath(roof, Paint()..color = const Color(0xFF0B202C));
    canvas.drawPath(
      Path()
        ..moveTo(body.left - 5 * u, body.top + u)
        ..lineTo(peak.dx, peak.dy)
        ..lineTo(body.right + 5 * u, body.top + u),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = u * 0.85
        ..color = const Color(0x6665828D),
    );
    canvas.drawLine(
      Offset(body.left - 5 * u, body.top + 3 * u),
      Offset(body.right + 5 * u, body.top + 3 * u),
      Paint()
        ..strokeWidth = u * 1.4
        ..color = const Color(0xFF091C26),
    );
    canvas.drawRect(
      Rect.fromLTWH(
        body.left + body.width * 0.46,
        body.bottom - body.height * 0.42,
        body.width * 0.14,
        body.height * 0.42,
      ),
      Paint()..color = const Color(0xFF0D232C),
    );
    for (final light in cabin.lights(scene)) {
      canvas.drawRect(
        light.inflate(u),
        Paint()..color = const Color(0xFF0A1C25),
      );
    }
  }

  void _paintForeground(Canvas canvas, _SceneGeometry scene) {
    final w = scene.size.width;
    final h = scene.size.height;
    final u = scene.unit;
    final silhouette = Paint()..color = const Color(0xFF081D25);
    for (final right in [false, true]) {
      final bank = Path()
        ..moveTo(right ? w : 0, h * 0.86)
        ..quadraticBezierTo(
          right ? w * 0.91 : w * 0.1,
          h * 0.92,
          right ? w * 0.79 : w * 0.24,
          h,
        )
        ..lineTo(right ? w : 0, h)
        ..close();
      canvas.drawPath(bank, silhouette);

      final grass = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF0A2028);
      for (var clump = 0; clump < 9; clump++) {
        final fraction = 0.015 + clump * 0.023;
        final root = Offset(
          w * (right ? 1 - fraction : fraction),
          h * (0.927 + 0.074 * clump / 8),
        );
        for (var blade = 0; blade < 5; blade++) {
          final length =
              (18 + 28 * (0.5 + 0.5 * math.sin(clump * 2.3 + blade * 1.7))) * u;
          final lean = (blade - 2) * 6 * u + (right ? -6 : 6) * u;
          grass.strokeWidth = (blade == 2 ? 1.2 : 0.7) * u;
          canvas.drawPath(
            Path()
              ..moveTo(root.dx, root.dy)
              ..quadraticBezierTo(
                root.dx + lean * 0.3,
                root.dy - length * 0.72,
                root.dx + lean,
                root.dy - length,
              ),
            grass,
          );
        }
      }
    }

    // Sparse overhanging twigs frame the scene without crossing the content.
    final branch = Path()
      ..moveTo(w * 1.02, h * 0.15)
      ..cubicTo(w * 0.98, h * 0.2, w * 0.94, h * 0.24, w * 0.85, h * 0.29)
      ..moveTo(w * 0.956, h * 0.226)
      ..quadraticBezierTo(w * 0.9, h * 0.214, w * 0.876, h * 0.182)
      ..moveTo(w * 0.918, h * 0.252)
      ..quadraticBezierTo(w * 0.922, h * 0.281, w * 0.898, h * 0.313);
    canvas.drawPath(
      branch,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.5 * u
        ..color = const Color(0xCC0B1B29),
    );
    for (var i = 0; i < 7; i++) {
      final anchor = scene.at(0.94 - i * 0.012, 0.239 + i * 0.008);
      final direction = i.isEven ? 1.0 : -1.0;
      final leaf = Path()
        ..moveTo(anchor.dx, anchor.dy)
        ..quadraticBezierTo(
          anchor.dx - 8 * u,
          anchor.dy - 5 * u * direction,
          anchor.dx - 13 * u,
          anchor.dy - 2 * u * direction,
        )
        ..quadraticBezierTo(
          anchor.dx - 6 * u,
          anchor.dy + 3 * u * direction,
          anchor.dx,
          anchor.dy,
        )
        ..close();
      canvas.drawPath(leaf, Paint()..color = const Color(0xBF0C2230));
    }
  }

  @override
  bool shouldRepaint(covariant _LandscapePainter oldDelegate) => false;
}

class _WeatherPainter extends CustomPainter {
  _WeatherPainter(this.weather) : super(repaint: weather);

  final Animation<double> weather;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scene = _SceneGeometry(size);
    final phase = weather.value * math.pi * 2;
    // Three light breaths per weather loop: visible within a few seconds,
    // without pulsing the text, controls, or the entire scene's brightness.
    final breath = 0.78 + 0.22 * math.sin(phase * 3);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    _paintMist(canvas, scene, phase);
    _paintWindows(canvas, scene, breath);
    _paintReflections(canvas, scene, phase, breath);
    _paintRain(canvas, scene);
    canvas.restore();
  }

  void _paintMist(Canvas canvas, _SceneGeometry scene, double phase) {
    // Low mist follows the river banks, leaving the upper reading area clear.
    // A stretched radial shader softens it without offscreen blur layers.
    for (var i = 0; i < 2; i++) {
      final drift = math.sin(phase + i * math.pi * 0.7);
      final center = scene.at(0.42 + i * 0.22 + drift * 0.035, 0.58 + i * 0.06);
      final height = scene.size.height * 0.075;
      final width = scene.size.width * (0.95 - i * 0.2);
      final radius = height / 2;
      final bounds = Rect.fromCircle(center: Offset.zero, radius: radius);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(width / height, 1);
      canvas.drawCircle(
        Offset.zero,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              _wetLight.withValues(alpha: 0.045 + 0.012 * drift),
              _wetLight.withValues(alpha: 0),
            ],
          ).createShader(bounds),
      );
      canvas.restore();
    }
  }

  void _paintWindows(Canvas canvas, _SceneGeometry scene, double breath) {
    final u = scene.unit;
    final frame = Paint()
      ..strokeWidth = math.max(0.45, u * 0.65)
      ..color = const Color(0xFF3B3430);
    for (final cabin in _cabins) {
      for (final window in cabin.lights(scene)) {
        // Rectangular light stays attached to real windows and their sills.
        canvas.drawRect(
          window.inflate(u * 1.6),
          Paint()..color = _warmLight.withValues(alpha: 0.045 * breath),
        );
        canvas.drawRect(
          window,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                _warmLight.withValues(alpha: 0.82 * breath),
                const Color(0xFFB78252).withValues(alpha: 0.74 * breath),
              ],
            ).createShader(window),
        );
        canvas.drawLine(window.topCenter, window.bottomCenter, frame);
        canvas.drawLine(window.centerLeft, window.centerRight, frame);
        canvas.drawLine(
          window.bottomLeft.translate(-u, u),
          window.bottomRight.translate(u, u),
          Paint()
            ..strokeWidth = u
            ..color = _warmLight.withValues(alpha: 0.23 * breath),
        );
      }
    }
  }

  void _paintReflections(
    Canvas canvas,
    _SceneGeometry scene,
    double phase,
    double breath,
  ) {
    canvas.save();
    canvas.clipPath(scene.river);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 25; i++) {
      final t = i / 24;
      final center = scene.at(
        0.65 + 0.08 * math.sin(t * math.pi * 1.7) - 0.08 * t,
        0.65 + t * 0.35,
      );
      final shimmer = math.sin(phase * 3 + i * 0.67);
      final halfWidth =
          scene.size.width * (0.003 + t * t * 0.048) * (1 + shimmer * 0.14);
      final y = center.dy + shimmer * scene.unit * (1.3 + t * 1.6);
      final warm = i == 4 || i == 9 || i == 14;
      stroke
        ..strokeWidth = scene.unit * (0.6 + t * 0.8)
        ..color = (warm ? _warmLight : _wetLight).withValues(
          alpha:
              (warm ? 0.23 : 0.25) * breath * (0.8 + 0.2 * math.sin(i * 2.1)),
        );
      canvas.drawPath(
        Path()
          ..moveTo(center.dx - halfWidth, y)
          ..quadraticBezierTo(
            center.dx,
            y + scene.unit * 0.5,
            center.dx + halfWidth,
            y - scene.unit * 0.3,
          ),
        stroke,
      );
    }
    canvas.restore();
  }

  void _paintRain(Canvas canvas, _SceneGeometry scene) {
    // Three long, slow falls. Integer cycles and edge fades make the 24-second
    // loop seamless; the middle of the content remains almost motionless.
    const drops = <(double, double, double)>[
      (0.14, 0.08, 13),
      (0.9, 0.43, 18),
      (0.77, 0.77, 11),
    ];
    for (final (x, offset, length) in drops) {
      final progress = (weather.value * 3 + offset) % 1;
      final fade = math.sin(progress * math.pi);
      final head = scene.at(x - progress * 0.035, progress);
      final tail = head.translate(
        length * scene.unit * 0.22,
        -length * scene.unit,
      );
      canvas.drawLine(
        tail,
        head,
        Paint()
          ..strokeWidth = math.max(0.5, scene.unit * 0.7)
          ..strokeCap = StrokeCap.round
          ..shader = LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [
              _wetLight.withValues(alpha: 0),
              _wetLight.withValues(alpha: 0.24 * fade),
            ],
          ).createShader(Rect.fromPoints(tail, head)),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WeatherPainter oldDelegate) =>
      oldDelegate.weather != weather;
}
