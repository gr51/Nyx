// 在页面顶部以跟随当前主题的浮层卡片展示提示消息与快捷操作，不遮挡底部输入栏。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

OverlayEntry? _activeNoticeEntry;

/// Dismisses any currently visible top notice.
void hideCurrentNyxNotice() {
  final entry = _activeNoticeEntry;
  _activeNoticeEntry = null;
  if (entry != null && entry.mounted) {
    entry.remove();
  }
}

/// Shows a top-aligned notice styled from the caller's [NyxTheme].
void showNyxNotice(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  bool isError = false,
  Duration duration = const Duration(seconds: 3),
}) {
  if (!context.mounted) return;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final theme = Theme.of(context);
  final entranceDuration = NyxMotion.duration(
    context,
    const Duration(milliseconds: 200),
  );
  final nyx =
      theme.extension<NyxTheme>() ??
      (theme.brightness == Brightness.dark
          ? NyxTheme.darkStar
          : NyxTheme.paperInk);
  if (overlay == null) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: duration,
          action: actionLabel != null && onAction != null
              ? SnackBarAction(label: actionLabel, onPressed: onAction)
              : null,
        ),
      );
    return;
  }

  hideCurrentNyxNotice();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (overlayContext) => _NyxTopNoticeHost(
      theme: theme,
      nyx: nyx,
      message: message,
      actionLabel: actionLabel,
      onAction: onAction,
      isError: isError,
      duration: duration,
      entranceDuration: entranceDuration,
      onDismissed: () {
        if (identical(_activeNoticeEntry, entry)) {
          _activeNoticeEntry = null;
        }
        if (entry.mounted) {
          entry.remove();
        }
      },
      onDisposed: () {
        if (identical(_activeNoticeEntry, entry)) {
          _activeNoticeEntry = null;
        }
      },
    ),
  );
  _activeNoticeEntry = entry;
  overlay.insert(entry);
}

class _NyxTopNoticeHost extends StatefulWidget {
  const _NyxTopNoticeHost({
    required this.theme,
    required this.nyx,
    required this.message,
    required this.isError,
    required this.duration,
    required this.entranceDuration,
    required this.onDismissed,
    required this.onDisposed,
    this.actionLabel,
    this.onAction,
  });

  final ThemeData theme;
  final NyxTheme nyx;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool isError;
  final Duration duration;
  final Duration entranceDuration;
  final VoidCallback onDismissed;
  final VoidCallback onDisposed;

  @override
  State<_NyxTopNoticeHost> createState() => _NyxTopNoticeHostState();
}

class _NyxTopNoticeHostState extends State<_NyxTopNoticeHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.entranceDuration,
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, -0.35),
    end: Offset.zero,
  ).animate(_fade);

  Timer? _timer;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _controller.forward();
    if (!widget.isError && widget.onAction == null) {
      _timer = Timer(widget.duration, _dismiss);
    }
  }

  Future<void> _dismiss() async {
    if (_dismissing || !mounted) return;
    _dismissing = true;
    _timer?.cancel();
    await _controller.reverse();
    if (mounted) widget.onDismissed();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    widget.onDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final colors = theme.colorScheme;
    final nyx = widget.nyx;
    final top = MediaQuery.paddingOf(context).top + 10;
    final iconColor = widget.isError ? colors.error : nyx.accent;
    final isDark = nyx.brightness == Brightness.dark;

    return Positioned(
      top: top,
      left: 16,
      right: 16,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SlideTransition(
            position: _slide,
            child: FadeTransition(
              opacity: _fade,
              child: Dismissible(
                key: const ValueKey('nyx-top-notice'),
                direction: DismissDirection.up,
                onDismissed: (_) => widget.onDismissed(),
                child: Material(
                  color: nyx.surface,
                  elevation: 6,
                  shadowColor: nyx.text.withValues(alpha: isDark ? 0.45 : 0.14),
                  surfaceTintColor: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: widget.isError
                          ? colors.error.withValues(alpha: 0.45)
                          : nyx.border,
                    ),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _dismiss,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                      child: Row(
                        children: [
                          Icon(
                            widget.isError
                                ? Icons.error_outline_rounded
                                : Icons.info_outline_rounded,
                            size: 19,
                            color: iconColor,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                widget.message,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: nyx.text,
                                ),
                              ),
                            ),
                          ),
                          if (widget.actionLabel case final label?
                              when widget.onAction != null) ...[
                            const SizedBox(width: 6),
                            TextButton(
                              onPressed: () {
                                final action = widget.onAction!;
                                _timer?.cancel();
                                widget.onDismissed();
                                action();
                              },
                              style: TextButton.styleFrom(
                                foregroundColor: nyx.accent,
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                              child: Text(label),
                            ),
                          ],
                        ],
                      ),
                    ),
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
