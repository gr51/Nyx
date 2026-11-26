// 提供视觉小说与聊天回复的备选分页控件、水平轻扫切换与轻触觉反馈。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class GalgameReplyPager extends StatelessWidget {
  const GalgameReplyPager({
    super.key,
    required this.index,
    required this.total,
    this.onPrevious,
    this.onNext,
  });

  final int index;
  final int total;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  void _step(VoidCallback? callback) {
    if (callback == null) return;
    HapticFeedback.selectionClick();
    callback();
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: '上一个备选回复',
        onPressed: onPrevious == null ? null : () => _step(onPrevious),
        icon: const Icon(Icons.chevron_left_rounded),
      ),
      Semantics(
        label: '备选回复',
        value: '第 ${index + 1} 条，共 $total 条',
        excludeSemantics: true,
        child: Text(
          '${index + 1} / $total',
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ),
      IconButton(
        tooltip: '下一个备选回复',
        onPressed: onNext == null ? null : () => _step(onNext),
        icon: const Icon(Icons.chevron_right_rounded),
      ),
    ],
  );
}

/// Handles reply alternatives on the message itself, not on the drawer edges.
class GalgameReplySwipe extends StatefulWidget {
  const GalgameReplySwipe({
    super.key,
    required this.child,
    this.onPrevious,
    this.onNext,
  });

  final Widget child;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  State<GalgameReplySwipe> createState() => _GalgameReplySwipeState();
}

class _GalgameReplySwipeState extends State<GalgameReplySwipe> {
  double _distance = 0;

  @override
  Widget build(BuildContext context) {
    if (widget.onPrevious == null && widget.onNext == null) return widget.child;
    final direction = Directionality.of(context);
    return GestureDetector(
      excludeFromSemantics: true,
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => _distance = 0,
      onHorizontalDragUpdate: (details) =>
          _distance += details.primaryDelta ?? 0,
      onHorizontalDragEnd: (_) {
        final forward = direction == TextDirection.ltr ? -_distance : _distance;
        if (forward >= 36 && widget.onNext != null) {
          HapticFeedback.selectionClick();
          widget.onNext!();
        } else if (forward <= -36 && widget.onPrevious != null) {
          HapticFeedback.selectionClick();
          widget.onPrevious!();
        }
      },
      child: widget.child,
    );
  }
}
