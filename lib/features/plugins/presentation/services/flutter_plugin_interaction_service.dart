// 用原生对话框与应用通知承载插件交互，按调用 owner 撤销而不触碰其他界面。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import '../../domain/services/plugin_interaction_service.dart';

final class PluginInteractionScope extends InheritedWidget {
  const PluginInteractionScope({
    super.key,
    required this.service,
    required super.child,
  });

  final PluginInteractionService service;
  static PluginInteractionService? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PluginInteractionScope>()
      ?.service;

  @override
  bool updateShouldNotify(PluginInteractionScope oldWidget) =>
      !identical(service, oldWidget.service);
}

final class FlutterPluginInteractionService
    implements PluginInteractionService {
  FlutterPluginInteractionService({
    required this._context,
    required this._isCurrent,
  });

  final BuildContext Function() _context;
  final bool Function() _isCurrent;
  final _popups = <Object, _OwnedPopup>{};
  final _notices = <(Object, String), _OwnedNotice>{};
  var _serial = 0;
  var _disposed = false;

  bool _current(bool Function() current) {
    try {
      return !_disposed && _isCurrent() && current();
    } on Object {
      return false;
    }
  }

  @override
  Future<PluginPopupResult> popup(
    PluginPopupRequest request, {
    required Object owner,
    required bool Function() isCurrent,
    required Future<void> cancelled,
  }) async {
    if (!_current(isCurrent)) throw const PluginInteractionCancelled();
    if (_popups.length >= 8 || _popups.containsKey(owner)) {
      throw StateError('busy');
    }
    final operation = _OwnedPopup();
    _popups[owner] = operation;
    var revoked = false;
    void Function()? revoke = () {
      revoked = true;
      operation.close?.call();
    };
    unawaited(
      cancelled.then<void>(
        (_) => revoke?.call(),
        onError: (Object _) => revoke?.call(),
      ),
    );
    try {
      await Future<void>.value();
      if (revoked || !_current(isCurrent)) {
        throw const PluginInteractionCancelled();
      }
      final context = _context();
      if (!context.mounted) throw const PluginInteractionCancelled();
      final navigator = Navigator.of(context, rootNavigator: true);
      final route = DialogRoute<PluginPopupResult>(
        context: context,
        barrierDismissible: true,
        requestFocus: true,
        traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
        builder: (_) => _PluginPopupDialog(request: request),
      );
      void dismiss() {
        if (operation.finished) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!operation.finished && navigator.mounted && route.isActive) {
            navigator.removeRoute(route);
          }
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }

      operation.close = dismiss;
      final result = await navigator.push(route);
      if (revoked || !_current(isCurrent)) {
        throw const PluginInteractionCancelled();
      }
      return result ?? const PluginPopupResult(code: null);
    } finally {
      revoke = null;
      operation.finish();
      if (identical(_popups[owner], operation)) _popups.remove(owner);
    }
  }

  @override
  Future<String> notify(
    PluginNoticeRequest request, {
    required Object owner,
    required bool Function() isCurrent,
    required Future<void> cancelled,
  }) async {
    if (!_current(isCurrent)) throw const PluginInteractionCancelled();
    final id = request.id ?? 'notice-${++_serial}';
    final key = (owner, id);
    if (_notices.length >= 32 && !_notices.containsKey(key)) {
      throw StateError('busy');
    }
    var revoked = false;
    void Function()? revoke;
    unawaited(
      cancelled.then<void>(
        (_) {
          revoked = true;
          revoke?.call();
        },
        onError: (Object _) {
          revoked = true;
          revoke?.call();
        },
      ),
    );
    await Future<void>.value();
    if (revoked || !_current(isCurrent)) {
      throw const PluginInteractionCancelled();
    }
    final context = _context();
    if (!context.mounted) throw const PluginInteractionCancelled();
    _notices.remove(key)?.close();
    late final _OwnedNotice notice;
    final close = showNyxNotice(
      context,
      request.title.isEmpty
          ? request.message
          : '${request.title}\n${request.message}',
      isError: request.kind == PluginNoticeKind.error,
      icon: switch (request.kind) {
        PluginNoticeKind.success => Icons.check_circle_outline_rounded,
        PluginNoticeKind.warning => Icons.warning_amber_rounded,
        PluginNoticeKind.error => Icons.error_outline_rounded,
        PluginNoticeKind.info => Icons.info_outline_rounded,
      },
      duration: request.duration,
      onDismissed: () {
        if (identical(_notices[key], notice)) _notices.remove(key);
        notice.close();
      },
    );
    notice = _OwnedNotice(close);
    _notices[key] = notice;
    void retire() {
      if (identical(_notices[key], notice)) _notices.remove(key);
      notice.close();
    }

    revoke = retire;
    notice.onClosed = () => revoke = null;
    if (request.kind != PluginNoticeKind.error) {
      notice.timer = Timer(
        request.duration + const Duration(seconds: 1),
        retire,
      );
    }
    return id;
  }

  @override
  Future<void> clearNotices({required Object owner, String? id}) async {
    for (final key in _notices.keys.toList()) {
      if (key.$1 == owner && (id == null || id == key.$2)) {
        _notices.remove(key)?.close();
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final popup in _popups.values.toList()) {
      popup.close?.call();
    }
    for (final notice in _notices.values.toList()) {
      notice.close();
    }
    _notices.clear();
  }
}

final class _OwnedPopup {
  void Function()? close;
  bool finished = false;
  void finish() {
    finished = true;
    close = null;
  }
}

final class _OwnedNotice {
  _OwnedNotice(this._close);
  final void Function() _close;
  Timer? timer;
  void Function()? onClosed;
  bool _closed = false;
  void close() {
    if (_closed) return;
    _closed = true;
    timer?.cancel();
    onClosed?.call();
    onClosed = null;
    _close();
  }
}

final class _PluginPopupDialog extends StatefulWidget {
  const _PluginPopupDialog({required this.request});
  final PluginPopupRequest request;
  @override
  State<_PluginPopupDialog> createState() => _PluginPopupDialogState();
}

final class _PluginPopupDialogState extends State<_PluginPopupDialog> {
  late final _input = TextEditingController(text: widget.request.defaultValue);
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    final theme = Theme.of(context);
    final nyx = NyxSurfaceTokens.of(theme);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final size = MediaQuery.sizeOf(context);
    final maxHeight = (size.height - viewInsets.bottom - 48)
        .clamp(80.0, 640.0)
        .toDouble();
    void finish(int code) => Navigator.pop(
      context,
      PluginPopupResult(
        code: code,
        value: request.kind == PluginPopupKind.input ? _input.text : null,
      ),
    );
    final isInput = request.kind == PluginPopupKind.input;
    final isConfirm = request.kind == PluginPopupKind.confirm;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      backgroundColor: nyx.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: nyx.border.withValues(alpha: 0.8)),
      ),
      child: AnimatedPadding(
        duration: NyxMotion.duration(
          context,
          const Duration(milliseconds: 160),
        ),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(bottom: viewInsets.bottom > 0 ? 8 : 0),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 520, maxHeight: maxHeight),
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 20, 22, 10),
                    child: Text(
                      request.title.isEmpty
                          ? NyxStrings.tr(context, '插件交互', 'Plugin Prompt')
                          : request.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: nyx.text,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (request.message.isNotEmpty)
                          SelectableText(
                            request.message,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: nyx.text,
                              height: 1.45,
                            ),
                          ),
                        if (isInput) ...[
                          const SizedBox(height: 16),
                          TextField(
                            controller: _input,
                            autofocus: true,
                            maxLength: 32768,
                            minLines: request.multiline ? 3 : 1,
                            maxLines: request.multiline ? 8 : 1,
                            textInputAction: request.multiline
                                ? TextInputAction.newline
                                : TextInputAction.done,
                            decoration: InputDecoration(
                              labelText: NyxStrings.tr(context, '输入内容', 'Input'),
                              hintText: NyxStrings.tr(context, '请输入内容', 'Enter text'),
                              counterText: '',
                            ),
                            onSubmitted: request.multiline
                                ? null
                                : (_) => finish(1),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (var i = 0; i < request.customButtons.length; i++)
                          TextButton(
                            onPressed: () => finish(1001 + i),
                            child: Text(request.customButtons[i]),
                          ),
                        if (isConfirm || isInput)
                          TextButton(
                            onPressed: () => finish(0),
                            child: Text(request.cancelLabel),
                          ),
                        FilledButton(
                          onPressed: () => finish(1),
                          child: Text(request.confirmLabel),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
