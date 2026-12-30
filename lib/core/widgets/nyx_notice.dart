// 在页面顶部以跟随当前主题的浮层卡片展示提示消息与快捷操作，不遮挡底部输入栏。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

VoidCallback? _activeNoticeDismiss;

/// 关闭当前顶部通知，包含已插入但尚未绘制的浮层。
void hideCurrentNyxNotice() {
  final dismiss = _activeNoticeDismiss;
  _activeNoticeDismiss = null;
  dismiss?.call();
}

/// 展示顶部通知并返回只关闭本条通知的幂等回调。
///
/// 非错误提示默认在 [duration] 后自动消失，带操作按钮的提示同样适用；
/// 需要一直停留直到手动关闭时传 `persistent: true`。
VoidCallback showNyxNotice(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  bool isError = false,
  Duration duration = const Duration(seconds: 3),
  IconData? icon,
  VoidCallback? onDismissed,
  bool persistent = false,
}) {
  if (!context.mounted) return () {};
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final theme = Theme.of(context);
  final entranceDuration = NyxMotion.duration(
    context,
    const Duration(milliseconds: 200),
  );
  final nyx = NyxSurfaceTokens.of(theme);
  if (overlay == null) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return () {};
    messenger.hideCurrentSnackBar();
    final controller = messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: duration,
        action: actionLabel != null && onAction != null
            ? SnackBarAction(label: actionLabel, onPressed: onAction)
            : null,
      ),
    );
    unawaited(controller.closed.then<void>((_) => onDismissed?.call()));
    return () { controller.close(); };
  }

  hideCurrentNyxNotice();
  late final OverlayEntry entry;
  var removed = false;
  var notified = false;
  void notifyDismissed() {
    if (notified) return;
    notified = true;
    onDismissed?.call();
  }
  void dismiss() {
    if (removed) return;
    removed = true;
    if (identical(_activeNoticeDismiss, dismiss)) _activeNoticeDismiss = null;
    entry.remove();
    notifyDismissed();
  }
  entry = OverlayEntry(
    builder: (overlayContext) => _NyxTopNoticeHost(
      theme: theme,
      nyx: nyx,
      message: message,
      actionLabel: actionLabel,
      onAction: onAction,
      isError: isError,
      icon: icon,
      duration: duration,
      persistent: persistent,
      entranceDuration: entranceDuration,
      onDismissed: dismiss,
      onDisposed: notifyDismissed,
    ),
  );
  _activeNoticeDismiss = dismiss;
  overlay.insert(entry);
  return dismiss;
}

class _NyxTopNoticeHost extends StatefulWidget {
  const _NyxTopNoticeHost({
    required this.theme,
    required this.nyx,
    required this.message,
    required this.isError,
    required this.duration,
    required this.persistent,
    required this.entranceDuration,
    required this.onDismissed,
    required this.onDisposed,
    this.actionLabel,
    this.onAction,
    this.icon,
  });

  final ThemeData theme;
  final NyxSurfaceTokens nyx;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool isError;
  final IconData? icon;
  final Duration duration;
  final bool persistent;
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
    // 错误提示保留到手动关闭，避免失败原因在阅读前消失。
    if (!widget.persistent && !widget.isError) {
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
                            widget.icon ??
                                (widget.isError
                                    ? Icons.error_outline_rounded
                                    : Icons.info_outline_rounded),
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
