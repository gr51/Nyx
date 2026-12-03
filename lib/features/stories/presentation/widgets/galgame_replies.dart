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
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    alignment: WrapAlignment.center,
    spacing: 2,
    runSpacing: 4,
    children: [
      IconButton(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          visualDensity: VisualDensity.standard,
        ),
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
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ),
      IconButton(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          visualDensity: VisualDensity.standard,
        ),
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
  double? _distance;

  @override
  void didUpdateWidget(GalgameReplySwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onPrevious != oldWidget.onPrevious ||
        widget.onNext != oldWidget.onNext) {
      // 同一舞台可复用到另一条消息，旧手势不能翻动新回复。
      _distance = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _distance = null;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onPrevious == null && widget.onNext == null) return widget.child;
    final direction = Directionality.of(context);
    return GestureDetector(
      excludeFromSemantics: true,
      behavior: HitTestBehavior.opaque,
      onHorizontalDragDown: (_) => _distance = 0,
      onHorizontalDragUpdate: (details) {
        if (_distance case final distance?) {
          _distance = distance + (details.primaryDelta ?? 0);
        }
      },
      onHorizontalDragCancel: () => _distance = null,
      onHorizontalDragEnd: (_) {
        final distance = _distance;
        _distance = null;
        if (distance == null) return;
        final forward = direction == TextDirection.ltr ? -distance : distance;
        final step = forward >= 36
            ? widget.onNext
            : forward <= -36
            ? widget.onPrevious
            : null;
        if (step == null) return;
        HapticFeedback.selectionClick();
        step();
      },
      child: widget.child,
    );
  }
}
