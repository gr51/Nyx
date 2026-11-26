// 以默认收起的轻量折叠块展示当前生成的临时思考内容，不参与正文、履历或保存。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class ChatReasoningPanel extends StatefulWidget {
  const ChatReasoningPanel({super.key, required this.text});

  final String text;

  @override
  State<ChatReasoningPanel> createState() => _ChatReasoningPanelState();
}

class _ChatReasoningPanelState extends State<ChatReasoningPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    if (widget.text.isEmpty) return const SizedBox.shrink();
    final nyx = context.nyx;
    final theme = Theme.of(context);
    final reduced = NyxMotion.reduced(context);
    final icon = Icon(Icons.chevron_right_rounded, size: 18, color: nyx.muted);
    final content = !_expanded
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsetsDirectional.only(start: 16, bottom: 10),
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
                  child: SingleChildScrollView(
                    primary: false,
                    child: SelectableText(
                      widget.text,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: nyx.muted,
                        fontSize: nyx.readingSize,
                        fontFamily: nyx.readingFontFamily,
                        height: nyx.lineHeight ?? 1.55,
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
              onTap: () => setState(() => _expanded = !_expanded),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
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
                      const SizedBox(width: 6),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: nyx.accent.withValues(alpha: 0.72),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '思考过程',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: nyx.muted,
                          ),
                        ),
                      ),
                    ],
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
