// 渲染可滚动对话记录，保留上翻位置并提供返回最新消息的入口。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class ChatTranscript extends StatefulWidget {
  const ChatTranscript({
    super.key,
    required this.header,
    required this.messages,
    required this.emptyState,
    this.status,
    this.latestRequest = 0,
    this.scrollToIndex,
    this.scrollToRequest = 0,
    this.highlightedIndex,
    this.onImmersiveChanged,
    this.onTapBackground,
    this.onRevealHeader,
  });

  final Widget header;
  final List<Widget> messages;
  final Widget emptyState;
  final Widget? status;

  /// Changes only for an accepted submission, not streaming or draft updates.
  final int latestRequest;

  /// 当需要定位到某条消息时传入其下标，由本组件直接滚动过去而不卸载对话树。
  final int? scrollToIndex;

  /// 每次触发跳转递增，用于驱动重复定位。
  final int scrollToRequest;

  /// 当前高亮指示条所在消息下标。
  final int? highlightedIndex;

  /// 上滑深读历史时通知外壳收敛顶栏，下滑或回到底部时立即恢复。
  final ValueChanged<bool>? onImmersiveChanged;

  /// 轻点空白阅读区用于切换沉浸显隐。
  final VoidCallback? onTapBackground;

  /// 沉浸模式下用户上滑手势呼出顶栏。
  final VoidCallback? onRevealHeader;

  @override
  State<ChatTranscript> createState() => _ChatTranscriptState();
}

class _ChatTranscriptState extends State<ChatTranscript> {
  final _scroll = ScrollController();
  final _targetItemKey = GlobalKey();
  bool _follow = true;
  bool _scheduled = false;
  bool _userDragging = false;
  bool _immersive = false;
  bool _showReturnToLatest = false;
  Timer? _hideReturnTimer;
  double _lastScrollPixels = 0;
  double _upwardTravel = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    if (widget.scrollToIndex != null) {
      _follow = false;
      _scheduleScrollToTarget(widget.scrollToIndex!);
    } else {
      _scheduleFollow();
    }
  }

  @override
  void didUpdateWidget(ChatTranscript oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.latestRequest != oldWidget.latestRequest) {
      _userDragging = false;
      _follow = true;
      _setImmersive(false);
      _scheduleFollow();
    } else if (widget.messages.length > oldWidget.messages.length &&
        widget.messages.lastOrNull?.key ==
            ValueKey('pending-assistant:${_pendingSessionId(widget.messages)}')) {
      // 插件按钮或卡片触发发送不经过底部输入框的 onSubmit，新挂出的临时发送态同样强制滚到底部。
      _userDragging = false;
      _follow = true;
      _setImmersive(false);
      _scheduleFollow();
    } else if (widget.scrollToIndex != null &&
        (widget.scrollToRequest != oldWidget.scrollToRequest ||
            widget.scrollToIndex != oldWidget.scrollToIndex)) {
      _userDragging = false;
      _follow = false;
      _setImmersive(false);
      _scheduleScrollToTarget(widget.scrollToIndex!);
    } else if (_follow && !_userDragging) {
      _scheduleFollow();
    }
  }

  static String _pendingSessionId(List<Widget> messages) {
    final key = messages.lastOrNull?.key;
    if (key is ValueKey<String> && key.value.startsWith('pending-assistant:')) {
      return key.value.substring('pending-assistant:'.length);
    }
    return '';
  }

  void _scheduleScrollToTarget(int targetIndex) {
    if (targetIndex < 0 || targetIndex >= widget.messages.length) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final ctx = _targetItemKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.2,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
        return;
      }
      final position = _scroll.position;
      final ratio = widget.messages.length <= 1
          ? 0.0
          : (targetIndex / (widget.messages.length - 1)).clamp(0.0, 1.0);
      final rough = position.maxScrollExtent * ratio;
      _scroll.jumpTo(
        rough.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final mountedCtx = _targetItemKey.currentContext;
        if (mountedCtx != null) {
          Scrollable.ensureVisible(
            mountedCtx,
            alignment: 0.2,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
          );
        }
      });
    });
  }

  void _setImmersive(bool value) {
    if (_immersive == value) return;
    _immersive = value;
    widget.onImmersiveChanged?.call(value);
  }

  void _onScroll() {
    // Listen to position changes, including ballistic motion after drag release.
    // Content growth, keyboard dismissal or composer resize must not turn off
    // an existing follow intent unless the user actively dragged away.
    final position = _scroll.position;
    final nearBottom = position.extentAfter < 48;
    // 用户主动拖动或惯性滑离底部时立即解除跟随，避免惯性结束或内容微调把页面顶回底部。
    final follow = nearBottom
        ? (!_userDragging ? true : _follow)
        : (_userDragging ? false : _follow);
    if (_follow != follow) {
      setState(() {
        _follow = follow;
        if (follow) {
          _hideReturnTimer?.cancel();
          _showReturnToLatest = false;
        }
      });
    }
    if (follow) {
      _upwardTravel = 0;
      _setImmersive(false);
    } else if (_userDragging) {
      _revealReturnToLatest();
      final delta = position.pixels - _lastScrollPixels;
      if (delta < -1.5) {
        _upwardTravel += -delta;
        if (_upwardTravel > 96) {
          _setImmersive(true);
        }
      } else if (delta > 12) {
        _upwardTravel = 0;
        _setImmersive(false);
      }
    }
    _lastScrollPixels = position.pixels;
  }

  void _revealReturnToLatest() {
    if (_follow) return;
    _hideReturnTimer?.cancel();
    if (!_showReturnToLatest) {
      setState(() => _showReturnToLatest = true);
    }
    _hideReturnTimer = Timer(const Duration(milliseconds: 1600), () {
      if (!mounted || _userDragging) return;
      if (_showReturnToLatest) {
        setState(() => _showReturnToLatest = false);
      }
    });
  }

  bool _onScrollActivity(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _userDragging = true;
      if (!_follow) _revealReturnToLatest();
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      if (!_follow) _revealReturnToLatest();
      final dy = notification.dragDetails!.primaryDelta ?? 0;
      if (dy < -6) {
        widget.onRevealHeader?.call();
      }
    } else if (notification is OverscrollNotification &&
        notification.dragDetails != null) {
      if (!_follow) _revealReturnToLatest();
      final dy = notification.dragDetails!.primaryDelta ?? 0;
      if (dy < -6) {
        widget.onRevealHeader?.call();
      }
    } else if (notification is ScrollEndNotification) {
      _userDragging = false;
      final nearBottom = notification.metrics.extentAfter < 48;
      if (!nearBottom && _follow) {
        setState(() => _follow = false);
      } else if (nearBottom && !_follow) {
        setState(() {
          _follow = true;
          _hideReturnTimer?.cancel();
          _showReturnToLatest = false;
        });
      }
      if (!_follow && _showReturnToLatest) {
        _revealReturnToLatest();
      }
      if (_follow) {
        _scheduleFollow();
      }
    }
    return false;
  }

  void _returnToLatest() {
    _userDragging = false;
    _upwardTravel = 0;
    _hideReturnTimer?.cancel();
    _setImmersive(false);
    setState(() {
      _follow = true;
      _showReturnToLatest = false;
    });
    _scheduleFollow();
  }

  void _scheduleFollow() {
    if (!_follow || _scheduled || _userDragging) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !_follow || _userDragging || !_scroll.hasClients) return;
      final position = _scroll.position;
      final gap = position.maxScrollExtent - position.pixels;
      if (gap.abs() > 0.5) {
        _scroll.jumpTo(position.maxScrollExtent);
      }
    });
    // ScrollMetricsNotification fires post-layout; ensure a frame runs even
    // when streaming animations have just stopped.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _hideReturnTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scrollView = CustomScrollView(
      controller: _scroll,
      primary: false,
      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
      slivers: [
        PinnedHeaderSliver(child: widget.header),
        if (widget.messages.isEmpty)
          SliverFillRemaining(hasScrollBody: false, child: widget.emptyState)
        else
          SliverLayoutBuilder(
            builder: (context, constraints) {
              final basePad =
                  context.nyx.layoutMode == NyxLayoutMode.novel ? 18.0 : 12.0;
              final extra = constraints.crossAxisExtent > 820
                  ? (constraints.crossAxisExtent - 820) / 2
                  : 0.0;
              final horizontal = basePad + extra;
              return SliverPadding(
                padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 10),
                sliver: SliverList.separated(
                  addAutomaticKeepAlives: false,
                  itemCount: widget.messages.length,
                  itemBuilder: (context, index) {
                    final item = widget.messages[index];
                    final isTarget = widget.scrollToIndex == index;
                    final isHighlighted = widget.highlightedIndex == index;
                    final isolated = RepaintBoundary(child: item);
                    if (!isTarget && !isHighlighted) return isolated;
                    return KeyedSubtree(
                      key: isTarget ? _targetItemKey : null,
                      child: isHighlighted
                          ? DecoratedBox(
                              decoration: BoxDecoration(
                                border: BorderDirectional(
                                  start: BorderSide(
                                    width: 3,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 8,
                                ),
                                child: isolated,
                              ),
                            )
                          : isolated,
                    );
                  },
                  separatorBuilder: (context, index) =>
                      SizedBox(height: context.nyx.messageSpacing),
                ),
              );
            },
          ),
        if (widget.status != null) SliverToBoxAdapter(child: widget.status),
      ],
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _onScrollActivity,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (notification) {
              // A lazy-sliver metrics update can arrive before a slow drag has
              // crossed the follow threshold. Never let it cancel that drag.
              if (notification.depth != 0 || _userDragging) return false;
              final metrics = notification.metrics;
              if (_scroll.hasClients &&
                  metrics.pixels > metrics.maxScrollExtent + 1) {
                // 内嵌卡片切换页签导致高度大幅收缩时，立即钳制到新 maxScrollExtent，避免视口悬空在空白区。
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted || _userDragging || !_scroll.hasClients) return;
                  final pos = _scroll.position;
                  if (pos.pixels > pos.maxScrollExtent + 0.5) {
                    _scroll.jumpTo(pos.maxScrollExtent);
                  }
                });
                return false;
              }
              if (!_follow && metrics.extentAfter < 48) {
                setState(() => _follow = true);
              }
              if (_follow && metrics.extentAfter > 0.5) {
                _scheduleFollow();
              }
              return false;
            },
            child: widget.onTapBackground == null
                ? scrollView
                : GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: widget.onTapBackground,
                    child: scrollView,
                  ),
          ),
        ),
        PositionedDirectional(
          end: 14,
          bottom: 10,
          child: IgnorePointer(
            ignoring: _follow || !_showReturnToLatest,
            child: AnimatedSlide(
              duration: NyxMotion.duration(context, NyxMotion.short),
              curve: Curves.easeOutCubic,
              offset: (_follow || !_showReturnToLatest)
                  ? const Offset(0, 0.35)
                  : Offset.zero,
              child: AnimatedOpacity(
                duration: NyxMotion.duration(context, NyxMotion.short),
                curve: Curves.easeOutCubic,
                opacity: (_follow || !_showReturnToLatest) ? 0.0 : 1.0,
                child: FilledButton.tonalIcon(
                  onPressed: _returnToLatest,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                  icon: const Icon(Icons.arrow_downward_rounded, size: 15),
                  label: Text(
                    NyxStrings.tr(context, '回到最新', 'Jump to latest'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
