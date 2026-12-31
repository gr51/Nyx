// 以默认收起的轻量折叠块展示当前生成的临时思考内容，流式生成时呈现脉冲提示且不参与正文或保存。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class ChatReasoningPanel extends StatefulWidget {
  const ChatReasoningPanel({
    super.key,
    required this.text,
    this.isStreaming = false,
  });

  final String text;
  final bool isStreaming;

  @override
  State<ChatReasoningPanel> createState() => _ChatReasoningPanelState();
}

class _ChatReasoningPanelState extends State<ChatReasoningPanel>
    with SingleTickerProviderStateMixin {
  static const double _bottomThreshold = 24;

  final ScrollController _scrollController = ScrollController();
  bool _expanded = false;
  bool _stickToBottom = true;
  bool _userDragging = false;
  bool _scrollScheduled = false;
  late final AnimationController _pulse;
  final Stopwatch _stopwatch = Stopwatch();
  int _elapsedSeconds = 0;
  bool _animating = false;

  void _syncTiming() {
    if (widget.isStreaming && widget.text.isNotEmpty) {
      if (!_stopwatch.isRunning) {
        _stopwatch
          ..reset()
          ..start();
        _elapsedSeconds = 0;
      }
    } else if (_stopwatch.isRunning) {
      _stopwatch.stop();
      _elapsedSeconds = _stopwatch.elapsed.inSeconds;
    }
  }

  void _syncPulse() {
    _syncTiming();
    final shouldAnimate =
        widget.isStreaming &&
        widget.text.isNotEmpty &&
        NyxMotion.ambient(context);
    if (shouldAnimate && !_animating) {
      _animating = true;
      _pulse.repeat();
    } else if (!shouldAnimate && _animating) {
      _animating = false;
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  void _scheduleScrollToBottom() {
    if (!_expanded || !_stickToBottom || _userDragging || _scrollScheduled) {
      return;
    }
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted ||
          !_expanded ||
          !_stickToBottom ||
          _userDragging ||
          !_scrollController.hasClients) {
        return;
      }
      final position = _scrollController.position;
      final gap = position.maxScrollExtent - position.pixels;
      if (gap.abs() > 0.5) {
        _scrollController.jumpTo(position.maxScrollExtent);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _toggleExpanded() {
    final nextExpanded = !_expanded;
    setState(() {
      _expanded = nextExpanded;
      if (nextExpanded) {
        _stickToBottom = true;
        _userDragging = false;
      }
    });
    if (nextExpanded) {
      _scheduleScrollToBottom();
    }
  }

  bool _onInnerScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _userDragging = true;
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      _stickToBottom = notification.metrics.extentAfter < _bottomThreshold;
    } else if (notification is ScrollEndNotification) {
      _userDragging = false;
      if (notification.metrics.extentAfter < _bottomThreshold) {
        _stickToBottom = true;
      }
    }
    return false;
  }

  bool _onInnerMetricsNotification(ScrollMetricsNotification notification) {
    if (notification.depth != 0 || !_expanded || _userDragging) return false;
    if (_stickToBottom && notification.metrics.extentAfter > 0.5) {
      _scheduleScrollToBottom();
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1450),
    );
    _pulse.addListener(() {
      if (!_stopwatch.isRunning) return;
      final seconds = _stopwatch.elapsed.inSeconds;
      if (seconds != _elapsedSeconds && mounted) {
        setState(() => _elapsedSeconds = seconds);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant ChatReasoningPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isStreaming != widget.isStreaming ||
        oldWidget.text.isEmpty != widget.text.isEmpty) {
      _syncPulse();
    }
    if (oldWidget.text != widget.text &&
        _expanded &&
        _stickToBottom &&
        !_userDragging) {
      _scheduleScrollToBottom();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.text.isEmpty) return const SizedBox.shrink();
    final nyx = context.nyx;
    final theme = Theme.of(context);
    final reduced = NyxMotion.reduced(context);
    final icon = Icon(Icons.chevron_right_rounded, size: 17, color: nyx.muted);
    final bodyStyle = theme.textTheme.bodySmall?.copyWith(
      color: nyx.muted,
      fontSize: nyx.readingSize,
      fontFamily: nyx.readingFontFamily,
      height: nyx.lineHeight ?? 1.55,
    );
    final content = !_expanded
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsetsDirectional.only(start: 14, bottom: 10),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: BorderSide(color: nyx.border, width: 2),
                ),
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 176),
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _onInnerScrollNotification,
                    child: NotificationListener<ScrollMetricsNotification>(
                      onNotification: _onInnerMetricsNotification,
                      child: SingleChildScrollView(
                        controller: _scrollController,
                        primary: false,
                        child: widget.isStreaming
                            ? Text(widget.text, style: bodyStyle)
                            : SelectableText(widget.text, style: bodyStyle),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          expanded: _expanded,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _toggleExpanded,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: AnimatedBuilder(
                    animation: _pulse,
                    builder: (context, _) {
                      final t = _animating ? _pulse.value : 0.0;
                      final ringScale = 0.65 + 0.7 * t;
                      final ringAlpha = _animating
                          ? (1.0 - t).clamp(0.0, 0.55)
                          : 0.0;
                      final dotScale = _animating
                          ? 0.86 + 0.2 * math.sin(t * 2 * math.pi)
                          : 1.0;
                      final shimmerStart = -0.65 + t * 2.3;
                      final title = Text(
                        NyxStrings.tr(context, '思考过程', 'Thinking'),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: widget.isStreaming ? nyx.text : nyx.muted,
                          fontWeight: widget.isStreaming
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      );
                      final titleWidget = !_animating
                          ? title
                          : ShaderMask(
                              blendMode: BlendMode.srcIn,
                              shaderCallback: (bounds) => LinearGradient(
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                                colors: [
                                  nyx.muted,
                                  nyx.text,
                                  nyx.muted,
                                ],
                                stops: [
                                  (shimmerStart - 0.28).clamp(0.0, 1.0),
                                  shimmerStart.clamp(0.0, 1.0),
                                  (shimmerStart + 0.28).clamp(0.0, 1.0),
                                ],
                              ).createShader(bounds),
                              child: title,
                            );
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (reduced)
                            RotatedBox(
                              quarterTurns: _expanded ? 1 : 0,
                              child: icon,
                            )
                          else
                            AnimatedRotation(
                              turns: _expanded ? 0.25 : 0,
                              duration: NyxMotion.short,
                              curve: NyxMotion.curve,
                              child: icon,
                            ),
                          const SizedBox(width: 5),
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                if (ringAlpha > 0)
                                  Transform.scale(
                                    scale: ringScale,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: nyx.accent.withValues(
                                            alpha: ringAlpha,
                                          ),
                                          width: 1.3,
                                        ),
                                      ),
                                      child: const SizedBox(
                                        width: 11,
                                        height: 11,
                                      ),
                                    ),
                                  ),
                                Transform.scale(
                                  scale: dotScale,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: nyx.accent.withValues(
                                        alpha: widget.isStreaming ? 0.9 : 0.65,
                                      ),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const SizedBox(width: 6, height: 6),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(child: titleWidget),
                          if (_elapsedSeconds > 0) ...[
                            const SizedBox(width: 6),
                            Text(
                              '${_elapsedSeconds}s',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: nyx.muted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
        // Reduced motion uses the final layout directly. A zero-duration
        // AnimatedSize can re-dirty its own layout when selectable text resizes.
        if (reduced)
          content
        else
          AnimatedSize(
            duration: NyxMotion.medium,
            curve: NyxMotion.curve,
            alignment: AlignmentDirectional.topStart,
            child: content,
          ),
      ],
    );
  }
}
