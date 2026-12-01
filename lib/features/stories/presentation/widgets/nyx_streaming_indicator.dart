// 展示流式生成中的呼吸微光与三点波浪动效，并在减弱动效或测试环境下平稳降级。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class NyxStreamingIndicator extends StatefulWidget {
  const NyxStreamingIndicator({
    super.key,
    this.compact = false,
    this.label = '正在思考回复',
    this.animateInTests = false,
  });

  final bool compact;
  final String label;
  final bool animateInTests;

  @override
  State<NyxStreamingIndicator> createState() => _NyxStreamingIndicatorState();
}

class _NyxStreamingIndicatorState extends State<NyxStreamingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _animating = false;

  bool _shouldAnimate(BuildContext context) {
    if (NyxMotion.reduced(context) || !TickerMode.valuesOf(context).enabled) {
      return false;
    }
    if (!widget.animateInTests &&
        WidgetsBinding.instance is! WidgetsFlutterBinding) {
      return false;
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate = _shouldAnimate(context);
    if (animate && !_animating) {
      _animating = true;
      _controller.repeat();
    } else if (!animate && _animating) {
      _animating = false;
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _animating ? _controller.value : 0.35;
        final orbPulse = 0.88 + 0.16 * math.sin(t * 2 * math.pi);
        final haloOpacity =
            0.14 + 0.16 * (0.5 + 0.5 * math.sin(t * 2 * math.pi));
        return Semantics(
          liveRegion: true,
          label: widget.label,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 10 : 12,
              vertical: widget.compact ? 5 : 7,
            ),
            decoration: BoxDecoration(
              color: nyx.accent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: nyx.accent.withValues(alpha: 0.18),
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: nyx.accent.withValues(alpha: haloOpacity),
                        ),
                        child: const SizedBox(width: 18, height: 18),
                      ),
                      Transform.scale(
                        scale: orbPulse,
                        child: Icon(
                          Icons.auto_awesome_rounded,
                          size: 13,
                          color: nyx.accent,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 7),
                if (!widget.compact) ...[
                  Flexible(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: nyx.accent,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.1,
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                ],
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      _WaveDot(
                        progress: (t + (2 - i) * 0.18) % 1.0,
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
    final scale = 0.68 + 0.42 * wave;
    final alpha = 0.35 + 0.65 * wave;
    return Transform.translate(
      offset: Offset(0, -1.8 * wave),
      child: Transform.scale(
        scale: scale,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color.withValues(alpha: alpha),
          ),
          child: const SizedBox(width: 5, height: 5),
        ),
      ),
    );
  }
}
