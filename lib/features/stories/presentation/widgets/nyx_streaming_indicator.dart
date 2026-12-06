// 展示流式生成中的脉冲光环、文字扫光、三点波浪动效与可选等待计时，并在禁用动画或测试环境下平稳降级。
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class NyxStreamingIndicator extends StatefulWidget {
  const NyxStreamingIndicator({
    super.key,
    this.compact = false,
    this.label = '正在思考回复',
    this.showElapsed = false,
    this.animateInTests = false,
  });

  final bool compact;
  final String label;
  final bool showElapsed;
  final bool animateInTests;

  @override
  State<NyxStreamingIndicator> createState() => _NyxStreamingIndicatorState();
}

class _NyxStreamingIndicatorState extends State<NyxStreamingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _elapsedTimer;
  final _stopwatch = Stopwatch();
  int _elapsedSeconds = 0;
  bool _animating = false;

  void _syncAnimation() {
    final animate = NyxMotion.ambient(
      context,
      animateInTests: widget.animateInTests,
    );
    if (animate && !_animating) {
      _animating = true;
      _controller.repeat();
    } else if (!animate && _animating) {
      _animating = false;
      _controller.stop();
    }
    _syncElapsedTimer(animate);
  }

  void _syncElapsedTimer(bool ambientActive) {
    final shouldTick = widget.showElapsed && !widget.compact && ambientActive;
    if (shouldTick && _elapsedTimer == null) {
      _stopwatch.start();
      _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        final seconds = _stopwatch.elapsed.inSeconds;
        if (seconds != _elapsedSeconds) {
          setState(() => _elapsedSeconds = seconds);
        }
      });
    } else if (!shouldTick && _elapsedTimer != null) {
      _elapsedTimer?.cancel();
      _elapsedTimer = null;
      _stopwatch.stop();
    }
  }

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1450),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant NyxStreamingIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animateInTests != widget.animateInTests ||
        oldWidget.showElapsed != widget.showElapsed ||
        oldWidget.compact != widget.compact) {
      _syncAnimation();
    }
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _stopwatch.stop();
    _controller.dispose();
    super.dispose();
  }

  String get _displayLabel {
    if (!widget.showElapsed || _elapsedSeconds < 3) {
      return widget.label;
    }
    return '${widget.label} · ${_elapsedSeconds}s';
  }

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final text = _displayLabel;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _animating ? _controller.value : 0.35;
        final pulse = _animating ? t : 0.35;
        final ringScale = 0.65 + 0.7 * pulse;
        final ringOpacity = _animating ? (1.0 - pulse).clamp(0.0, 0.55) : 0.28;
        final coreScale = 0.85 + 0.22 * math.sin(t * 2 * math.pi);
        final labelStyle = theme.textTheme.labelMedium?.copyWith(
          color: nyx.text,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.15,
        );
        final baseLabel = Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: labelStyle,
        );
        final shimmerStart = -0.65 + t * 2.3;
        final labelWidget = !_animating
            ? baseLabel
            : ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (bounds) => LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    nyx.text.withValues(alpha: 0.68),
                    nyx.text,
                    nyx.text.withValues(alpha: 0.68),
                  ],
                  stops: [
                    (shimmerStart - 0.28).clamp(0.0, 1.0),
                    shimmerStart.clamp(0.0, 1.0),
                    (shimmerStart + 0.28).clamp(0.0, 1.0),
                  ],
                ).createShader(bounds),
                child: baseLabel,
              );

        return Semantics(
          liveRegion: true,
          label: text,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 9 : 11,
              vertical: widget.compact ? 4.5 : 6,
            ),
            decoration: BoxDecoration(
              color: isDark
                  ? nyx.surfaceAlt.withValues(alpha: 0.88)
                  : nyx.surface.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: nyx.border.withValues(alpha: isDark ? 0.85 : 0.9),
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Transform.scale(
                        scale: ringScale,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: nyx.accent.withValues(alpha: ringOpacity),
                              width: 1.4,
                            ),
                          ),
                          child: const SizedBox(width: 12, height: 12),
                        ),
                      ),
                      Transform.scale(
                        scale: coreScale,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: nyx.accent,
                          ),
                          child: const SizedBox(width: 5.5, height: 5.5),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!widget.compact) ...[
                  const SizedBox(width: 7),
                  Flexible(child: labelWidget),
                ],
                const SizedBox(width: 7),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      if (i > 0) const SizedBox(width: 3.5),
                      _WaveDot(
                        progress: (t + (2 - i) * 0.17) % 1.0,
                        color: nyx.accent,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _WaveDot extends StatelessWidget {
  const _WaveDot({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final wave = 0.5 + 0.5 * math.sin(progress * 2 * math.pi);
    final scale = 0.65 + 0.48 * wave;
    final alpha = 0.28 + 0.72 * wave;
    return Transform.translate(
      offset: Offset(0, 0.8 - 3.2 * wave),
      child: Transform.scale(
        scale: scale,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color.withValues(alpha: alpha),
          ),
          child: const SizedBox(width: 4.5, height: 4.5),
        ),
      ),
    );
  }
}
