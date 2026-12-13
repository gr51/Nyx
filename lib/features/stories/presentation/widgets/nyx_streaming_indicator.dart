// 以克制的呼吸圆点与静谧文案提示模型首字等待状态，无 ShaderMask 逐帧开销。
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class NyxStreamingIndicator extends StatefulWidget {
  const NyxStreamingIndicator({
    super.key,
    this.compact = false,
    this.label,
    this.showElapsed = false,
    this.animateInTests = false,
  });

  final bool compact;
  final String? label;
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
      duration: const Duration(milliseconds: 1100),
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

  String _displayLabel(BuildContext context) {
    final base = widget.label ?? NyxStrings.tr(context, '正在思考', 'Thinking');
    if (!widget.showElapsed || _elapsedSeconds < 3) {
      return base;
    }
    return '$base · ${_elapsedSeconds}s';
  }

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final theme = Theme.of(context);
    final text = _displayLabel(context);
    return Semantics(
      liveRegion: true,
      label: text,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: widget.compact ? 2 : 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    spacing: 2.5,
                    children: [
                      for (var i = 0; i < 4; i++)
                        Builder(
                          builder: (_) {
                            final phase = _animating
                                ? (_controller.value * 2 * math.pi) - i * 0.85
                                : i * 0.6;
                            final wave = 0.5 + 0.5 * math.sin(phase);
                            final barHeight = 4.0 + 9.0 * wave;
                            final barAlpha = 0.35 + 0.6 * wave;
                            return Container(
                              width: 2.2,
                              height: barHeight,
                              decoration: BoxDecoration(
                                color: nyx.accent.withValues(alpha: barAlpha),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            );
                          },
                        ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: nyx.muted,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
