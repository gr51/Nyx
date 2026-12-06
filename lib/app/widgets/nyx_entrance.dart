// 在首页已挂载后衔接启动画面，控制入场动画与交互开放时机。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

/// Reveals the already-mounted home without adding a splash route.
class NyxEntrance extends StatefulWidget {
  const NyxEntrance({
    super.key,
    required this.background,
    required this.child,
    required this.backgroundColor,
    this.ready,
    this.iconAssetPath = 'assets/brand/nyx_static_icon.png',
  });

  static const duration = Duration(milliseconds: 850);
  static const dissolveStart = Duration(milliseconds: 650);
  static const dissolveDuration = Duration(milliseconds: 200);
  static const inputAt = Duration(milliseconds: 750);
  static const splashKey = ValueKey<String>('nyx-entrance-splash');
  static const waitingKey = ValueKey<String>('nyx-entrance-waiting');
  static const backgroundTickerKey = ValueKey<String>(
    'nyx-entrance-background-ticker',
  );

  final Widget background;
  final Widget child;
  final Color backgroundColor;
  final String iconAssetPath;

  /// Gates the animation, not the first frame or layout of the home.
  final Future<void>? ready;

  @override
  State<NyxEntrance> createState() => _NyxEntranceState();
}

class _NyxEntranceState extends State<NyxEntrance>
    with SingleTickerProviderStateMixin {
  static const _inhaleEndMs = 600;
  static const _holdEndMs = 650;

  late final AnimationController _controller;
  late final AppLifecycleListener _lifecycle;
  bool _ready = false;
  bool _startScheduled = false;
  bool _finished = false;
  bool _acceptsInput = false;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
            vsync: this,
            duration: NyxEntrance.duration,
            animationBehavior: AnimationBehavior.preserve,
          )
          ..addListener(_updateInput)
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed) _finish();
          });
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.resumed) {
          _scheduleStartAfterFrame();
        } else if (_controller.isAnimating ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached) {
          _finish();
        }
      },
    );

    final ready = widget.ready;
    _ready = ready == null;
    ready?.then<void>(
      (_) {
        if (!mounted || _finished) return;
        setState(() => _ready = true);
        _scheduleStartAfterFrame();
      },
      onError: (Object error, StackTrace stack) {
        if (mounted) _finish();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (NyxMotion.reduced(context) ||
        !TickerMode.valuesOf(context).enabled ||
        lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.paused) {
      _finish();
      return;
    }
    if (_ready) _scheduleStartAfterFrame();
  }

  void _scheduleStartAfterFrame() {
    if (!_ready || _finished || _controller.isAnimating || _startScheduled) {
      return;
    }
    _startScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startScheduled = false;
      if (!mounted || !_ready || _finished || _controller.isAnimating) return;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      // Cold starts can rasterize while Android is briefly inactive.
      if (lifecycle == null || lifecycle == AppLifecycleState.resumed) {
        _controller.forward();
      }
    });
  }

  void _updateInput() {
    if (_finished) return;
    final elapsed = _controller.value * NyxEntrance.duration.inMilliseconds;
    final next = elapsed >= NyxEntrance.inputAt.inMilliseconds;
    if (next != _acceptsInput && mounted) {
      setState(() => _acceptsInput = next);
    }
  }

  void _finish() {
    if (_finished) return;
    _controller.stop();
    setState(() {
      _finished = true;
      _acceptsInput = true;
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _finished ? null : (_) => _finish(),
      child: ColoredBox(
        color: widget.backgroundColor,
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: ExcludeSemantics(
                child: TickerMode(
                  key: NyxEntrance.backgroundTickerKey,
                  enabled: _finished,
                  child: RepaintBoundary(child: widget.background),
                ),
              ),
            ),
            IgnorePointer(
              ignoring: !_acceptsInput,
              child: ExcludeFocus(
                excluding: !_acceptsInput,
                child: ExcludeSemantics(
                  excluding: !_finished,
                  child: widget.child,
                ),
              ),
            ),
            if (!_ready && !_finished)
              IgnorePointer(
                child: RepaintBoundary(
                  key: NyxEntrance.waitingKey,
                  child: ExcludeSemantics(
                    // Keep the home covered and use the exact t=0 composition.
                    child: _buildFrame(_buildPortrait()),
                  ),
                ),
              ),
            if (_ready && !_finished)
              RepaintBoundary(
                key: NyxEntrance.splashKey,
                child: ExcludeSemantics(
                  child: AnimatedBuilder(
                    animation: _controller,
                    child: _buildPortrait(),
                    builder: (context, portrait) => _buildFrame(portrait!),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPortrait() {
    // Android renders the system splash artwork at 192 dp. Keep the waiting
    // image and the first animation frame at that same size and center.
    return ClipOval(
      child: SizedBox.square(
        dimension: 192,
        child: Image.asset(
          widget.iconAssetPath,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stack) => const ColoredBox(
            color: Color(0x14FFFFFF),
            child: Center(
              child: Icon(Icons.auto_awesome, size: 56, color: Colors.white),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFrame(Widget portrait) {
    final end = NyxEntrance.duration.inMilliseconds;
    final dissolveStart = NyxEntrance.dissolveStart.inMilliseconds;
    final elapsed = _controller.value * end;
    final inhale = _phase(elapsed, 0, _inhaleEndMs);
    final exhale = _phase(elapsed, _holdEndMs, end);
    final breath = elapsed < _inhaleEndMs
        ? 0.5 * (1 - math.cos(math.pi * inhale))
        : elapsed < _holdEndMs
        ? 1 +
              0.015 *
                  math.sin(math.pi * _phase(elapsed, _inhaleEndMs, _holdEndMs))
        : 0.5 * (1 + math.cos(math.pi * exhale));
    final dissolve = _phase(elapsed, dissolveStart, end);

    final isDarkBg = widget.backgroundColor.computeLuminance() < 0.5;
    final haloColor = isDarkBg ? Colors.white : const Color(0xFF18181D);

    // The waiting portrait and this first frame share the same circle, size
    // and center as the system splash; breath starts from that exact state.
    final frame = AbsorbPointer(
      child: ColoredBox(
        color: widget.backgroundColor,
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox.square(
              dimension: 300,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _StarlightHaloPainter(
                        breath: breath,
                        ringPhase: _phase(elapsed, 45, end),
                        tint: haloColor,
                      ),
                    ),
                  ),
                  Transform.translate(
                    offset: Offset(0, -6 * breath),
                    child: Transform.scale(
                      scale: 1 + 0.075 * breath,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: haloColor.withValues(
                                alpha: (isDarkBg ? 0.12 : 0.10) * breath,
                              ),
                              blurRadius: 20 + 14 * breath,
                            ),
                          ],
                        ),
                        child: portrait,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    // The same clipped cells reveal pixels and pass pointer events through.
    return elapsed < dissolveStart
        ? frame
        : ClipPath(
            clipper: _DiagonalBlockDissolveClipper(dissolve),
            child: frame,
          );
  }

  static double _phase(double elapsed, int start, int end) =>
      ((elapsed - start) / (end - start)).clamp(0.0, 1.0).toDouble();
}

class _StarlightHaloPainter extends CustomPainter {
  _StarlightHaloPainter({
    required this.breath,
    required this.ringPhase,
    required this.tint,
  });

  final double breath;
  final double ringPhase;
  final Color tint;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var i = 0; i < 2; i++) {
      final p = (ringPhase - 0.28 * i).clamp(0.0, 1.0).toDouble();
      final appear = Curves.easeOut.transform(math.min(1.0, p / 0.22));
      ring.color = tint.withValues(alpha: 0.28 * appear * (1 - p));
      canvas.drawCircle(center, 104 + 44 * p, ring);
    }

    final star = center.translate(0, -120 - 6 * breath);
    final radius = 11 + 4 * breath;
    final inner = radius * 0.09;
    final path = Path()
      ..moveTo(star.dx, star.dy - radius)
      ..quadraticBezierTo(
        star.dx + inner,
        star.dy - inner,
        star.dx + radius,
        star.dy,
      )
      ..quadraticBezierTo(
        star.dx + inner,
        star.dy + inner,
        star.dx,
        star.dy + radius,
      )
      ..quadraticBezierTo(
        star.dx - inner,
        star.dy + inner,
        star.dx - radius,
        star.dy,
      )
      ..quadraticBezierTo(
        star.dx - inner,
        star.dy - inner,
        star.dx,
        star.dy - radius,
      )
      ..close();
    canvas.drawPath(
      path,
      Paint()..color = tint.withValues(alpha: 0.85 * breath),
    );
  }

  @override
  bool shouldRepaint(_StarlightHaloPainter oldDelegate) =>
      oldDelegate.breath != breath ||
      oldDelegate.ringPhase != ringPhase ||
      oldDelegate.tint != tint;
}

class _DiagonalBlockDissolveClipper extends CustomClipper<Path> {
  const _DiagonalBlockDissolveClipper(this.progress);

  final double progress;

  @override
  Path getClip(Size size) {
    const blockSize = 28.0;
    const cellDuration = 0.36;
    const jitterWeight = 0.14;
    final path = Path();
    final columns = (size.width / blockSize).ceil();
    final rows = (size.height / blockSize).ceil();
    final lastDiagonal = math.max(1, columns + rows - 2);

    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        final diagonal = (row + column) / lastDiagonal;
        final seed = math.sin(column * 127.1 + row * 311.7) * 43758.5453;
        final jitter = seed - seed.floorToDouble();
        final start =
            (diagonal * (1 - jitterWeight) + jitter * jitterWeight) *
            (1 - cellDuration);
        final local = ((progress - start) / cellDuration)
            .clamp(0.0, 1.0)
            .toDouble();
        if (local == 1) continue;
        final extent = (blockSize + 1.2) * (1 - local * local);
        path.addRect(
          Rect.fromCenter(
            center: Offset((column + 0.5) * blockSize, (row + 0.5) * blockSize),
            width: extent,
            height: extent,
          ),
        );
      }
    }
    return path;
  }

  @override
  bool shouldReclip(_DiagonalBlockDissolveClipper oldClipper) =>
      oldClipper.progress != progress;
}
