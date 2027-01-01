// 消息楼层子组件：候选翻页条、快捷操作栏与流式推理折叠面板。
part of 'chat_dialogue_message.dart';

class _MessageReplyPager extends StatelessWidget {
  const _MessageReplyPager({required this.controls});

  final ChatReplyControls controls;

  void _step(VoidCallback? callback) {
    if (callback == null) return;
    HapticFeedback.selectionClick();
    callback();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final nyx = context.nyx;
    final pagerButtonStyle = IconButton.styleFrom(
      foregroundColor: nyx.muted,
      disabledForegroundColor: nyx.muted.withValues(alpha: 0.35),
      minimumSize: const Size(44, 40),
      fixedSize: const Size(44, 40),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.padded,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 4,
      children: [
        IconButton(
          tooltip: s.text('上一个备选回复', 'Previous reply'),
          style: pagerButtonStyle,
          onPressed: controls.previous == null
              ? null
              : () => _step(controls.previous),
          icon: const Icon(Icons.chevron_left_rounded, size: 18),
        ),
        Semantics(
          label: s.text('备选回复', 'Alternative replies'),
          value: s.text(
            '第 ${controls.index + 1} 条，共 ${controls.total} 条',
            '${controls.index + 1} of ${controls.total}',
          ),
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              '${controls.index + 1} / ${controls.total}',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: nyx.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: s.text('下一个备选回复', 'Next reply'),
          style: pagerButtonStyle,
          onPressed: controls.next == null ? null : () => _step(controls.next),
          icon: const Icon(Icons.chevron_right_rounded, size: 18),
        ),
      ],
    );
  }
}

class _ReplyQuickBar extends StatelessWidget {
  const _ReplyQuickBar({
    this.onRegenerate,
    this.onResend,
    this.onContinue,
    this.onCopy,
    this.onMore,
  });

  final VoidCallback? onRegenerate;
  final VoidCallback? onResend;
  final VoidCallback? onContinue;
  final VoidCallback? onCopy;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final nyx = context.nyx;
    return Wrap(
      spacing: 2,
      runSpacing: 2,
      children: [
        if (onRegenerate != null)
          _QuickIconAction(
            tooltip: s.text('重新生成', 'Regenerate'),
            icon: Icons.refresh_rounded,
            color: nyx.muted,
            onPressed: onRegenerate!,
          ),
        if (onResend != null)
          _QuickIconAction(
            tooltip: s.text('重发', 'Resend'),
            icon: Icons.send_rounded,
            color: nyx.muted,
            onPressed: onResend!,
          ),
        if (onContinue != null)
          _QuickIconAction(
            tooltip: s.text('继续生成', 'Continue'),
            icon: Icons.fast_forward_rounded,
            color: nyx.muted,
            onPressed: onContinue!,
          ),
        if (onCopy != null)
          _QuickIconAction(
            tooltip: s.text('复制内容', 'Copy'),
            icon: Icons.content_copy_rounded,
            color: nyx.muted,
            onPressed: onCopy!,
          ),
        if (onMore != null)
          _QuickIconAction(
            tooltip: s.text('更多消息操作', 'More actions'),
            icon: Icons.more_horiz_rounded,
            color: nyx.muted,
            onPressed: onMore!,
          ),
      ],
    );
  }
}

class _QuickIconAction extends StatelessWidget {
  const _QuickIconAction({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    constraints: const BoxConstraints.tightFor(width: 40, height: 36),
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.compact,
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: color.withValues(alpha: 0.72),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    icon: Icon(icon, size: 16),
  );
}

/// 流式思考折叠面板：展开后自动跟随最新思考内容滚到底部，用户手动上滑时停止拉回。
class _ChatStreamingReasoningPanel extends StatefulWidget {
  const _ChatStreamingReasoningPanel({
    required this.text,
    this.isStreaming = false,
  });

  final String text;
  final bool isStreaming;

  @override
  State<_ChatStreamingReasoningPanel> createState() =>
      _ChatStreamingReasoningPanelState();
}

class _ChatStreamingReasoningPanelState
    extends State<_ChatStreamingReasoningPanel>
    with SingleTickerProviderStateMixin {
  static const double _bottomThreshold = 24;

  final ScrollController _scrollController = ScrollController();
  late final AnimationController _pulse;
  final Stopwatch _stopwatch = Stopwatch();
  Timer? _elapsedTimer;
  int _elapsedSeconds = 0;
  bool _animating = false;
  bool _expanded = false;
  bool _stickToBottom = true;
  bool _userDragging = false;
  bool _scrollScheduled = false;

  void _syncTiming() {
    if (widget.isStreaming && widget.text.isNotEmpty) {
      if (!_stopwatch.isRunning) {
        _stopwatch
          ..reset()
          ..start();
        _elapsedSeconds = 0;
      }
      _elapsedTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !_stopwatch.isRunning) return;
        final seconds = _stopwatch.elapsed.inSeconds;
        if (seconds != _elapsedSeconds) {
          setState(() => _elapsedSeconds = seconds);
        }
      });
    } else {
      _elapsedTimer?.cancel();
      _elapsedTimer = null;
      if (_stopwatch.isRunning) {
        _stopwatch.stop();
        _elapsedSeconds = _stopwatch.elapsed.inSeconds;
      }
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

  void _ensureOuterVisible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_expanded || Scrollable.maybeOf(context) == null) {
        return;
      }
      Scrollable.ensureVisible(
        context,
        alignment: 1.0,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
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
      _ensureOuterVisible();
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
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant _ChatStreamingReasoningPanel oldWidget) {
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
    _elapsedTimer?.cancel();
    _stopwatch.stop();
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
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (reduced)
                        RotatedBox(quarterTurns: _expanded ? 1 : 0, child: icon)
                      else
                        AnimatedRotation(
                          turns: _expanded ? 0.25 : 0,
                          duration: NyxMotion.short,
                          curve: NyxMotion.curve,
                          child: icon,
                        ),
                      const SizedBox(width: 5),
                      RepaintBoundary(
                        child: SizedBox(
                          width: 12,
                          height: 12,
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
                              return Stack(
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
                                          alpha: widget.isStreaming
                                              ? 0.9
                                              : 0.65,
                                        ),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const SizedBox(
                                        width: 6,
                                        height: 6,
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          NyxStrings.tr(context, '思考过程', 'Thinking'),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: widget.isStreaming ? nyx.text : nyx.muted,
                            fontWeight: widget.isStreaming
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                      if (_elapsedSeconds > 0) ...[
                        const SizedBox(width: 6),
                        Text(
                          '${_elapsedSeconds}s',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: nyx.muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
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
