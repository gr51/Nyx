// 将已授权的会话文档挂到插件沙箱，按需在消息楼层和离屏位置之间移动。
import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/takeover_debug.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_action.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_assets.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_failure.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_projection.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_script_sandbox.dart';

import '../../data/services/card_view_authorization_store.dart';
import '../view_models/chat_card_assets.dart';
import '../widgets/chat_card_action_dialog.dart';
import 'chat_card_surface_runtime.dart';
import 'chat_sandbox_document_source.dart';

/// 承载当前卡运行时获准读取的会话文档和后台脚本。
final class ChatConversationSandbox extends StatefulWidget {
  const ChatConversationSandbox({
    super.key,
    required this.request,
    required this.registry,
    required this.pluginId,
    required this.cardId,
    required this.document,
    required this.isCurrent,
    required this.buildConversation,
    this.inlineMessageFilter,
    this.autoAuthorized = false,
  });

  final ChatCardSurfaceRequest request;
  final NyxPluginRuntimeRegistry registry;
  final String pluginId;
  final String cardId;
  final NyxScriptSandboxDocument document;
  final bool Function() isCurrent;
  final Widget Function(BuildContext context, ChatInlineCardBinding binding)
  buildConversation;
  final bool Function(String messageKey)? inlineMessageFilter;
  final bool autoAuthorized;

  @override
  State<ChatConversationSandbox> createState() =>
      _ChatConversationSandboxState();
}

final class _ChatConversationSandboxState
    extends State<ChatConversationSandbox> {
  var _sandboxKey = GlobalKey();
  final _backgroundProjection = SandboxProjection(messages: const []);
  ChatSandboxDocumentProjection? _document;
  (String, Object)? _slot;
  Future<SandboxAssets?>? _resources;
  bool _invalidDocument = false;
  bool _authorizing = false;
  bool _confirmingAction = false;
  bool _sandboxFailed = false;
  bool _sandboxReady = false;
  bool _initialGatePassed = false;
  Timer? _gateTimer;
  bool _gateTimedOut = false;

  bool get _authorized =>
      widget.autoAuthorized ||
      CardViewAuthorizationStore.isAuthorized(
        sessionId: widget.registry.sessionId,
        characterId: widget.cardId,
      );

  bool get _current =>
      mounted &&
      widget.isCurrent() &&
      (_authorized || widget.document.staticFallback);

  @override
  void initState() {
    super.initState();
    _listen(widget);
    _updateProjection();
  }

  void _listen(ChatConversationSandbox view) {
    view.request.chat.addListener(_refresh);
    view.request.display?.addListener(_refresh);
  }

  void _unlisten(ChatConversationSandbox view) {
    view.request.chat.removeListener(_refresh);
    view.request.display?.removeListener(_refresh);
  }

  @override
  void didUpdateWidget(ChatConversationSandbox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.request.chat, widget.request.chat) ||
        !identical(oldWidget.request.display, widget.request.display)) {
      _unlisten(oldWidget);
      _listen(widget);
    }
    if (!identical(oldWidget.request.characters, widget.request.characters)) {
      _resources = null;
      _sandboxFailed = false;
    }
    _updateProjection();
  }

  @override
  void dispose() {
    _gateTimer?.cancel();
    _unlisten(widget);
    super.dispose();
  }

  Duration _gateTimeoutDuration(ChatSandboxDocumentProjection? document) {
    var totalChars = 0;
    var frameCount = 0;
    if (document != null) {
      frameCount = document.projection.frames.length;
      for (final frame in document.projection.frames) {
        totalChars += frame.document.length;
      }
    }
    for (final script in widget.document.backgroundScripts) {
      totalChars += script.source.length;
    }
    // 按卡片文档与脚本总量估算兜底上限；渲染完成后会通过 onReadyChanged 立即放行，不会干等。
    var ms = switch (totalChars) {
      < 50 * 1024 => 2500,
      < 200 * 1024 => 4000,
      < 600 * 1024 => 6000,
      _ => 8000,
    };
    final extraUnits =
        (frameCount > 1 ? frameCount - 1 : 0) +
        widget.document.backgroundScripts.length;
    ms = (ms + extraUnits * 500).clamp(2500, 10000);
    return Duration(milliseconds: ms);
  }

  void _armGateTimeout(ChatSandboxDocumentProjection? document) {
    if (_gateTimedOut || _gateTimer != null) return;
    _gateTimer = Timer(_gateTimeoutDuration(document), () {
      _gateTimer = null;
      if (mounted && !_gateTimedOut) {
        setState(() {
          _gateTimedOut = true;
          _initialGatePassed = true;
        });
      }
    });
  }

  void _refresh() {
    if (mounted && _updateProjection()) setState(() {});
  }

  bool _updateProjection() {
    final session = widget.request.chat.currentSession;
    if (!widget.isCurrent() || session == null) return false;
    ChatSandboxDocumentProjection? next;
    try {
      next = projectChatSandboxDocuments(
        session,
        display: widget.request.display,
        includeBackgroundDock:
            _authorized && widget.document.backgroundScripts.isNotEmpty,
      );
    } on SandboxException {
      // 超限的文档保留聊天正文，并撤销上一投影的帧请求。
    }
    final invalid = next == null;
    final changed =
        _invalidDocument != invalid ||
        _document?.messageKey != next?.messageKey ||
        _document?.messageId != next?.messageId ||
        _document?.conversationSurfaceTriggered !=
            next?.conversationSurfaceTriggered ||
        (next != null && _document?.projection.sameAs(next.projection) != true);
    _invalidDocument = invalid;
    if (changed) {
      _document = next;
      _writeProjectionDebug(next, invalid);
    }
    return changed;
  }

  void _writeProjectionDebug(
    ChatSandboxDocumentProjection? projection,
    bool invalid,
  ) {
    if (!kDebugMode) return;
    final message = projection?.projection.messages.firstOrNull;
    unawaited(
      writeTakeoverDebug({
        'messageKey': projection?.messageKey,
        'conversationSurfaceTriggered':
            projection?.conversationSurfaceTriggered ?? false,
        'request': {
          'messageId': projection?.messageId,
          'textLength': message?.text.length,
          'documentCount': message?.documents?.length ?? 0,
          'backgroundScriptIds': [
            for (final script in widget.document.backgroundScripts) script.id,
          ],
          'authorized': _authorized,
        },
        'result': {
          'projected': projection?.messageKey != null,
          'frameCount': projection?.projection.frames.length ?? 0,
          'invalid': invalid,
        },
      }, name: 'nyx-message-surface-debug.json'),
    );
  }

  Future<SandboxAssets?> _load() async {
    await CardViewAuthorizationStore.ensureLoaded();
    final session = widget.request.chat.currentSession;
    if (!_current || session == null) return null;
    return loadChatCardAssets(
      widget.request.characters,
      session.character,
      includeBundledScripts: _authorized,
    );
  }

  Future<void> _authorize() async {
    final chat = widget.request.chat;
    final token = chat.captureSettings();
    if (_authorizing || token == null || !widget.isCurrent()) return;
    final sessionId = widget.registry.sessionId;
    final cardId = widget.cardId;
    _authorizing = true;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('启用卡片脚本？'),
          content: const Text('卡片脚本将通过当前插件访问本会话，操作范围由该插件的权限决定。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('启用'),
            ),
          ],
        ),
      );
      if (accepted != true ||
          !mounted ||
          !widget.isCurrent() ||
          !chat.isSettingsCurrent(token)) {
        return;
      }
      await CardViewAuthorizationStore.grant(
        sessionId: sessionId,
        characterId: cardId,
      );
      if (mounted && widget.isCurrent()) setState(() => _resources = null);
    } on Exception {
      if (mounted && widget.isCurrent()) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('卡片脚本授权保存失败')));
      }
    } finally {
      _authorizing = false;
    }
  }

  void _slotChanged(String key, Object owner, bool attached) {
    if (!mounted) return;
    if (kDebugMode) debugPrint('[NyxConversationSandbox] slot changed key=$key attached=$attached doc=${_document?.messageKey}');
    if (attached && _document?.messageKey == key) {
      setState(() => _slot = (key, owner));
    } else if (identical(_slot?.$2, owner)) {
      setState(() => _slot = null);
    }
  }

  void _sandboxFailureChanged(Key key, bool failed) {
    if (mounted && key == _sandboxKey && _sandboxFailed != failed) {
      setState(() => _sandboxFailed = failed);
    }
  }

  bool _ownsFrame(SandboxFrame frame) =>
      _current &&
      _slot?.$1 == _document?.messageKey &&
      (_document?.projection.frames.any(frame.sameAs) ?? false);

  Future<void> _confirmAction(SandboxAction action) async {
    if (_confirmingAction || _authorized || !_ownsFrame(action.frame)) return;
    final chat = widget.request.chat;
    final settings = chat.captureSettings();
    if (settings == null) return;
    final continuing = action.kind == SandboxActionKind.continueReply;
    final unavailable = continuing ? '当前回复无法续写' : '当前无法发送回复';
    void showUnavailable() =>
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(unavailable)));
    if (!(continuing ? chat.canContinueLast : chat.canSend)) {
      showUnavailable();
      return;
    }
    final route = ModalRoute.of(context);
    _confirmingAction = true;
    try {
      final text = await confirmChatCardAction(context, action);
      if (text == null ||
          !mounted ||
          !(route?.isCurrent ?? true) ||
          !identical(chat, widget.request.chat) ||
          !chat.isSettingsCurrent(settings) ||
          !_ownsFrame(action.frame)) {
        return;
      }
      final accepted = continuing ? chat.continueLast() : chat.send(text);
      if (!accepted) showUnavailable();
    } finally {
      _confirmingAction = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final document = _document;
    final session = widget.request.chat.currentSession;
    final messageKey = document?.messageKey;
    final inline =
        messageKey != null &&
        (widget.inlineMessageFilter?.call(messageKey) ?? true);
    final mountedInline = inline && _slot?.$1 == messageKey;
    final relevant =
        messageKey != null ||
        _invalidDocument ||
        widget.document.backgroundScripts.isNotEmpty;
    final cachedResources = relevant && widget.isCurrent() && session != null
        ? cachedChatCardAssets(
            widget.request.characters,
            session.character,
            includeBundledScripts: _authorized,
          )
        : null;
    return FutureBuilder<SandboxAssets?>(
      initialData: cachedResources,
      future: relevant && widget.isCurrent()
          ? (cachedResources != null ? null : _resources ??= _load())
          : null,
      builder: (context, snapshot) {
        Widget? action;
        Widget? sandbox;
        final resources = cachedResources ?? snapshot.data;
        final resourcesReady =
            cachedResources != null ||
            snapshot.connectionState == ConnectionState.done;
        final authorized = _authorized;
        final hasBackgroundScripts =
            authorized && widget.document.backgroundScripts.isNotEmpty;
        if (relevant && widget.isCurrent()) {
          if (snapshot.hasError || _invalidDocument) {
            action = TextButton(
              onPressed: _invalidDocument
                  ? null
                  : () => setState(() => _resources = null),
              child: Text(_invalidDocument ? '卡片文档超出限制' : '重试加载卡片脚本'),
            );
          } else if (resourcesReady) {
            if (!authorized) {
              action = TextButton(
                onPressed: _authorize,
                child: const Text('启用卡片脚本'),
              );
            }
            if (_current &&
                resources != null &&
                document != null &&
                (mountedInline || hasBackgroundScripts)) {
              final sandboxKey = _sandboxKey;
              sandbox = PluginScriptSandbox(
                key: sandboxKey,
                registry: widget.registry,
                pluginId: widget.pluginId,
                cardId: widget.cardId,
                protocol: widget.document.protocol,
                document: widget.document,
                isCurrent: () => _current && _authorized == authorized,
                staticMode: !authorized,
                onAction: authorized
                    ? null
                    : (action) => unawaited(_confirmAction(action)),
                // 离屏执行使用 Android 已有的纯后台文档入口。
                conversationProjection: mountedInline
                    ? document.projection
                    : _backgroundProjection,
                conversationAssets: resources,
                conversationMessageIds: {
                  if (document.messageId case final messageId?)
                    for (final message in document.projection.messages)
                      message.id: messageId,
                },
                isFrameCurrent: (frame) {
                  final same = identical(_document, document);
                  final owns = _ownsFrame(frame);
                  if (kDebugMode && !(same && owns)) {
                    debugPrint(
                      '[NyxConversationSandbox] frame stale same=$same owns=$owns '
                      'current=$_current slot=${_slot?.$1} '
                      'doc=${_document?.messageKey} '
                      'msg=${frame.messageId}/${frame.messageIndex}',
                    );
                  }
                  return same && owns;
                },
                onFailureChanged: (failed) =>
                    _sandboxFailureChanged(sandboxKey, failed),
                onReadyChanged: (ready) {
                  if (!mounted || !identical(_sandboxKey, sandboxKey)) return;
                  if (_sandboxReady == ready) return;
                  setState(() {
                    _sandboxReady = ready;
                    if (ready) _initialGatePassed = true;
                  });
                },
              );
              if (!mountedInline && _sandboxFailed) {
                action = TextButton(
                  onPressed: () => setState(() {
                    _sandboxFailed = false;
                    _sandboxKey = GlobalKey();
                  }),
                  child: const Text('重试加载卡片脚本'),
                );
              }
            }
          }
        }
        final canMountInline =
            inline &&
            document != null &&
            resourcesReady &&
            !snapshot.hasError &&
            resources != null &&
            _current;
        if (kDebugMode) {
          debugPrint('[NyxConversationSandbox] build key=$messageKey inline=$inline '
              'authorized=$authorized hasDoc=${document != null} resources=${resources != null} '
              'state=${snapshot.connectionState} err=${snapshot.hasError}'
              '${snapshot.hasError ? ' (${snapshot.error})' : ''} current=$_current '
              'slot=${_slot?.$1} mountedInline=$mountedInline canMount=$canMountInline '
              'bg=${widget.document.backgroundScripts.length}');
        }
        final inlineAction = canMountInline ? null : action;
        final hasInlineFrames =
            document != null && document.projection.frames.isNotEmpty;
        final needsInlineGate =
            !_initialGatePassed &&
            hasInlineFrames &&
            inline &&
            authorized &&
            !_gateTimedOut &&
            !_invalidDocument &&
            !snapshot.hasError &&
            !_sandboxFailed &&
            (!canMountInline || !mountedInline || !_sandboxReady);
        if (needsInlineGate) {
          _armGateTimeout(document);
        } else if (_gateTimer != null) {
          _gateTimer?.cancel();
          _gateTimer = null;
        }
        final binding = (
          sessionId: session?.id,
          messageKey: inline && (inlineAction != null || canMountInline)
              ? messageKey
              : null,
          card: !inline
              ? null
              : inlineAction ??
                    (!canMountInline
                        ? null
                        : _SandboxSlot(
                            key: ValueKey(messageKey),
                            onMount: (owner, active) =>
                                _slotChanged(messageKey, owner, active),
                            child: mountedInline
                                ? sandbox ?? const SizedBox.shrink()
                                : const SizedBox(height: 1),
                          )),
          loading: needsInlineGate,
        );
        return Stack(
          fit: StackFit.passthrough,
          children: [
            widget.buildConversation(context, binding),
            if (sandbox != null && !mountedInline)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: Offstage(child: sandbox),
              ),
            if (action != null && (!inline || canMountInline))
              Positioned(
                left: 12,
                top: kToolbarHeight,
                child: Material(child: action),
              ),
          ],
        );
      },
    );
  }
}

final class _SandboxSlot extends StatefulWidget {
  const _SandboxSlot({super.key, required this.onMount, required this.child});

  final void Function(Object owner, bool active) onMount;
  final Widget child;

  @override
  State<_SandboxSlot> createState() => _SandboxSlotState();
}

final class _SandboxSlotState extends State<_SandboxSlot>
    with AutomaticKeepAliveClientMixin<_SandboxSlot> {
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onMount(this, true);
    });
  }

  @override
  void dispose() {
    final onMount = widget.onMount;
    WidgetsBinding.instance.addPostFrameCallback((_) => onMount(this, false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
