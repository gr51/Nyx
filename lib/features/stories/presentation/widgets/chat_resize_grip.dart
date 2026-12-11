// 提供可长按或直接拖动的高度把手，支持累计位移、无障碍调节与可用视口约束。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

class ChatResizeGrip extends StatefulWidget {
  const ChatResizeGrip({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
    this.onReset,
    this.currentHeight,
    this.minimum = 56,
    this.maximum,
    this.maximumFraction = 0.5,
  });

  final double? value;
  final ValueChanged<double> onChanged;
  final String label;
  final VoidCallback? onReset;
  final double? Function()? currentHeight;
  final double minimum;
  final double? maximum;
  final double maximumFraction;

  static double maximumHeightOf(BuildContext context, double fraction) {
    final media = MediaQuery.of(context);
    final available = math.max(
      0.0,
      media.size.height - media.padding.vertical - media.viewInsets.bottom,
    );
    return available * fraction;
  }

  @override
  State<ChatResizeGrip> createState() => _ChatResizeGripState();
}

class _ChatResizeGripState extends State<ChatResizeGrip> {
  double? _startHeight;
  double _dragDistance = 0;

  double get _height =>
      widget.currentHeight?.call() ?? widget.value ?? widget.minimum;

  void _start() {
    _startHeight = _height;
    _dragDistance = 0;
  }

  void _resize(double height) {
    final viewportMaximum = ChatResizeGrip.maximumHeightOf(
      context,
      widget.maximumFraction,
    );
    final maximum = math.max(
      0.0,
      math.min(widget.maximum ?? viewportMaximum, viewportMaximum),
    );
    widget.onChanged(height.clamp(math.min(widget.minimum, maximum), maximum));
  }

  void _end() {
    _startHeight = null;
    _dragDistance = 0;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TextFieldTapRegion(
      child: Semantics(
        label: widget.label,
        hint: '长按或上下拖动调整高度',
        onIncrease: () => _resize(_height + 24),
        onDecrease: () => _resize(_height - 24),
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeUpDown,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTap: widget.onReset,
            onVerticalDragStart: (_) => _start(),
            onVerticalDragUpdate: (details) {
              if (_startHeight case final start?) {
                _dragDistance += details.primaryDelta ?? 0;
                _resize(start - _dragDistance);
              }
            },
            onVerticalDragEnd: (_) => _end(),
            onVerticalDragCancel: _end,
            onLongPressStart: (_) => _start(),
            onLongPressMoveUpdate: (details) {
              if (_startHeight case final start?) {
                _resize(start - details.offsetFromOrigin.dy);
              }
            },
            onLongPressEnd: (_) => _end(),
            onLongPressCancel: _end,
            child: SizedBox(
              height: 24,
              child: Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(alpha: 0.48),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
