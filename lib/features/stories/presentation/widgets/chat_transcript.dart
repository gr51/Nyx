// 渲染可滚动对话记录，保留上翻位置并提供返回最新消息的入口。
import 'package:material_ui/material_ui.dart';

class ChatTranscript extends StatefulWidget {
  const ChatTranscript({
    super.key,
    required this.header,
    this.searchBar,
    required this.messages,
    required this.emptyState,
    this.status,
    this.latestRequest = 0,
  });

  final Widget header;
  final Widget? searchBar;
  final List<Widget> messages;
  final Widget emptyState;
  final Widget? status;

  /// Changes only for an accepted submission, not streaming or draft updates.
  final int latestRequest;

  @override
  State<ChatTranscript> createState() => _ChatTranscriptState();
}

class _ChatTranscriptState extends State<ChatTranscript> {
  final _scroll = ScrollController();
  bool _follow = true;
  bool _scheduled = false;
  bool _userDragging = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _scheduleFollow();
  }

  @override
  void didUpdateWidget(ChatTranscript oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.latestRequest != oldWidget.latestRequest) {
      _userDragging = false;
      _follow = true;
    }
    _scheduleFollow();
  }

  void _onScroll() {
    // Listen to position changes, including ballistic motion after drag release.
    // Content growth alone must not turn off an existing follow intent.
    final follow = _scroll.position.extentAfter < 48;
    if (_follow != follow) setState(() => _follow = follow);
  }

  bool _onScrollActivity(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _userDragging = true;
    } else if (notification is ScrollEndNotification) {
      _userDragging = false;
      _scheduleFollow();
    }
    return false;
  }

  void _returnToLatest() {
    _userDragging = false;
    setState(() => _follow = true);
    _scheduleFollow();
  }

  void _scheduleFollow() {
    if (!_follow || _scheduled || _userDragging) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !_follow || _userDragging || !_scroll.hasClients) return;
      final position = _scroll.position;
      if (position.pixels != position.maxScrollExtent) {
        _scroll.jumpTo(position.maxScrollExtent);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
              if (!_follow && notification.metrics.extentAfter < 48) {
                setState(() => _follow = true);
              }
              // Recheck after viewport changes or lazy slivers reveal more content.
              _scheduleFollow();
              return false;
            },
            child: CustomScrollView(
              controller: _scroll,
              primary: false,
              slivers: [
                PinnedHeaderSliver(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [widget.header, ?widget.searchBar],
                  ),
                ),
                if (widget.messages.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: widget.emptyState,
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                    sliver: SliverList.separated(
                      itemCount: widget.messages.length,
                      itemBuilder: (context, index) => widget.messages[index],
                      separatorBuilder: (context, index) =>
                          const SizedBox(height: 12),
                    ),
                  ),
                if (widget.status != null)
                  SliverToBoxAdapter(child: widget.status),
              ],
            ),
          ),
        ),
        if (!_follow)
          PositionedDirectional(
            start: 16,
            end: 16,
            bottom: 12,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: FilledButton.tonalIcon(
                onPressed: _returnToLatest,
                icon: const Icon(Icons.arrow_downward_rounded, size: 16),
                label: const Text('回到最新'),
              ),
            ),
          ),
      ],
    );
  }
}
