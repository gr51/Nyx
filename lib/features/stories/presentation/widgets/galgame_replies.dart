// 提供视觉小说与聊天回复的备选分页控件、水平轻扫切换与轻触觉反馈。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final buttonStyle = IconButton.styleFrom(
      fixedSize: const Size(32, 32),
      minimumSize: const Size(32, 32),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      foregroundColor: colors.onSurfaceVariant,
      disabledForegroundColor: colors.onSurfaceVariant.withValues(alpha: 0.36),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.52),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.center,
        spacing: 0,
        runSpacing: 2,
        children: [
          IconButton(
            style: buttonStyle,
            tooltip: s.text('上一个备选回复', 'Previous reply'),
            onPressed: onPrevious == null ? null : () => _step(onPrevious),
            icon: const Icon(Icons.chevron_left_rounded, size: 18),
          ),
          Semantics(
            label: s.text('备选回复', 'Alternative replies'),
            value: s.text(
              '第 ${index + 1} 条，共 $total 条',
              '${index + 1} of $total',
            ),
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                '${index + 1} / $total',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          IconButton(
            style: buttonStyle,
            tooltip: s.text('下一个备选回复', 'Next reply'),
            onPressed: onNext == null ? null : () => _step(onNext),
            icon: const Icon(Icons.chevron_right_rounded, size: 18),
          ),
        ],
      ),
    );
  }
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
