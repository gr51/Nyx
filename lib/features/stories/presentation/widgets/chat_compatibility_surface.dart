// 显示当前会话的离线卡片，并把用户确认的回复或续写交给聊天宿主。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/compatibility/compatibility_action.dart';
import 'package:nyx/core/platform/compatibility/compatibility_failure.dart';
import 'package:nyx/core/platform/compatibility/compatibility_projection.dart';
import 'package:nyx/core/platform/compatibility/compatibility_surface.dart';
import 'package:nyx/core/platform/compatibility/frontend_document_detector.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/variables/variable_address.dart';
import '../../domain/variables/variable_snapshot.dart';
import '../view_models/chat_card_assets.dart';
import '../view_models/chat_display_text.dart';
import '../view_models/chat_variable_view.dart';
import '../view_models/chat_view_model.dart';
import 'chat_card_action_dialog.dart';

/// 只能放入有界的会话消息区，不能为每条消息创建实例。
/// variables 和 messageVariables 必须由真实宿主传入；本组件不构造变量 owner。
class ChatCompatibilitySurface extends StatefulWidget {
  const ChatCompatibilitySurface({
    super.key,
    required this.chat,
    required this.fallback,
    this.characters,
    this.active = true,
    this.display,
    this.readVariables,
    this.variables,
    this.messageVariables = const {},
    this.renderDepth = 4,
  });

  final ChatViewModel chat;
  final Widget fallback;
  final CharacterRepository? characters;
  final bool active;
  final ChatDisplayText? display;
  final ChatCompatibilityVariables? Function(ChatSession, Set<String>)? readVariables;
  final VariableSnapshot? variables;

  /// key 为 ChatDisplayText 的稳定消息 key；地址须与真实当前 swipe 对应。
  final Map<String, VariableAddress> messageVariables;
  final int renderDepth;

  @override
  State<ChatCompatibilitySurface> createState() => _ChatCompatibilitySurfaceState();
}

class _ChatCompatibilitySurfaceState extends State<ChatCompatibilitySurface>
    with WidgetsBindingObserver {
  CompatibilitySurface? _surface;
  CompatibilityProjection? _projection;
  CompatibilityIssue? _failure;
  String? _sessionId;
  Timer? _refreshTimer;
  int _activation = 0;
  bool _cards = false;
  bool _foreground = true;
  bool _hasCandidates = false;
  bool _confirmingAction = false;
  double? _viewport;

  bool get _enabled => widget.active && _foreground && _cards &&
      _projection?.frames.isNotEmpty == true &&
      widget.chat.captureSettings() != null &&
      defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.chat.addListener(_schedule);
    widget.display?.addListener(_schedule);
    _capture();
  }

  @override
  void didUpdateWidget(ChatCompatibilitySurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.chat, widget.chat)) {
      oldWidget.chat.removeListener(_schedule);
      widget.chat.addListener(_schedule);
      _dropSurface();
    } else if (!identical(oldWidget.characters, widget.characters)) {
      _dropSurface();
    }
    if (!identical(oldWidget.display, widget.display)) {
      oldWidget.display?.removeListener(_schedule);
      widget.display?.addListener(_schedule);
    }
    _capture();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _dropSurface();
    if (mounted) setState(_capture);
  }

  void _schedule() {
    if (!mounted) return;
    // 切会话、路由离开和移除文档先撤销旧资源；流式正文再合并小批更新。
    if (_sessionId != widget.chat.sessionId || !widget.active) {
      _dropSurface();
      setState(_capture);
      return;
    }
    _refreshTimer ??= Timer(const Duration(milliseconds: 80), () {
      _refreshTimer = null;
      if (mounted) setState(_capture);
    });
  }

  void _capture() {
    final session = widget.chat.currentSession;
    if (_sessionId != session?.id) {
      _dropSurface();
      _sessionId = session?.id;
      _cards = false;
    }
    if (session == null || widget.chat.loading || widget.chat.loadFailed) {
      _projection = null;
      _hasCandidates = false;
      _dropSurface();
      return;
    }
    try {
      _projection = _project(session);
      _failure = null;
      _hasCandidates = _projection!.frames.isNotEmpty;
      if (!_hasCandidates) _cards = false;
    } on CompatibilityException catch (error) {
      _projection = null;
      _failure = error.issue;
      _hasCandidates = true;
    }
    if (!_enabled) {
      _dropSurface();
    } else if (_surface case final surface?) {
      final projection = _projection!;
      unawaited(surface.replaceProjection(projection).then((accepted) {
        if (!mounted || !identical(surface, _surface) || accepted) return;
        setState(() => _failure = surface.failure ?? CompatibilityIssue.failed);
      }));
    }
  }

  CompatibilityProjection _project(ChatSession session) {
    final lines = <({String key, String text, int swipe, bool visible})>[
      if (session.openingVisibility != ChatMessageVisibility.deleted &&
          session.openingText.isNotEmpty)
        (
          key: ChatDisplayText.openingKey(session.id),
          text: session.openingText,
          swipe: 0,
          visible: session.openingVisibility == ChatMessageVisibility.visible,
        ),
      for (final turn in session.turns) ...[
        if (turn.userVisibility != ChatMessageVisibility.deleted)
          (
            key: ChatDisplayText.userKey(session.id, turn.id),
            text: turn.userText,
            swipe: 0,
            visible: turn.userVisibility == ChatMessageVisibility.visible,
          ),
        if (turn.assistantVisibility != ChatMessageVisibility.deleted)
          (
            key: ChatDisplayText.replyKey(session.id, turn.id),
            text: turn.assistantText,
            swipe: turn.selectedReply,
            visible: turn.assistantVisibility == ChatMessageVisibility.visible,
          ),
      ],
    ];
    // 只读取真正可能挂载的 HTML 卡片变量，不因普通消息的流式重绘反复建表。
    final depth = widget.renderDepth.clamp(0, 16).toInt();
    final recent = [
      for (final line in lines.skip(lines.length > depth ? lines.length - depth : 0))
        (
          key: line.key,
          swipe: line.swipe,
          text: !line.visible ? '' :
              widget.display?.of(line.key, line.text) ?? line.text,
        ),
    ];
    final candidates = {
      for (final line in recent)
        if (line.text.contains('<') && detectFrontendDocument(line.text) != null)
          line.key,
    };
    final scoped = candidates.isEmpty ? null : widget.readVariables?.call(session, candidates);
    return CompatibilityProjection(
      renderDepth: widget.renderDepth,
      messages: [
        for (final line in recent)
          _message(
            line.key,
            scoped?.messageVariables[line.key]?.swipeId ?? line.swipe,
            line.text,
            candidates.contains(line.key)
                ? _tables(session, line.key,
                    scoped?.messageVariables[line.key]?.swipeId ?? line.swipe, scoped)
                : const {},
          ),
      ],
    );
  }

  CompatibilityMessage _message(String key, int swipe, String text,
    Map<String, Map<String, Object?>> tables,
  ) {
    final id = _identifier(key);
    try {
      return CompatibilityMessage(id: id, selection: swipe, text: text, variables: tables);
    } on CompatibilityException catch (failure) {
      if (tables.isEmpty || failure.issue != CompatibilityIssue.inputTooLarge) rethrow;
      // Variables have stricter renderer limits than persistent storage.
      // Keep the offline document usable without an oversized projection.
      return CompatibilityMessage(id: id, selection: swipe, text: text);
    }
  }

  Map<String, Map<String, Object?>> _tables(
      ChatSession session, String key, int swipe, ChatCompatibilityVariables? scoped) {
    final snapshot = scoped?.snapshot ?? widget.variables;
    if (snapshot == null) return const {};
    final result = <String, Map<String, Object?>>{};
    for (final (scope, address) in <(String, VariableAddress)>[
      ('global', VariableAddress.global()),
      ('character', VariableAddress.character(session.character.id)),
      ('chat', VariableAddress.chat(session.id)),
    ]) {
      final values = snapshot.values[address];
      if (values != null) result[scope] = values.entries;
    }
    final address = (scoped?.messageVariables ?? widget.messageVariables)[key];
    if (address != null && address.scope == VariableScope.message &&
        address.ownerId == session.id && address.swipeId == swipe) {
      final values = snapshot.values[address];
      if (values != null) result['message'] = values.entries;
    }
    return result;
  }

  /// 可逆编码而非清洗标点，避免不同稳定消息 key 被替换成同一地址。
  String _identifier(String key) {
    final encoded = base64Url.encode(utf8.encode(key)).replaceAll('=', '');
    if (!isCompatibilityIdentifier(encoded)) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    return encoded;
  }

  Future<void> _attach(int viewId, int activation) async {
    final chat = widget.chat;
    final session = chat.currentSession;
    if (session == null || _sessionId != session.id) return;
    bool current() => mounted && _enabled && _activation == activation &&
        identical(chat, widget.chat) && identical(session, chat.currentSession);
    if (!current()) return;
    final assets = await loadChatCardAssets(widget.characters, session.character);
    final projection = _projection;
    if (!current() || projection == null || _surface != null) return;
    final surface = CompatibilitySurface(
      sessionId: _identifier(session.id),
      epoch: activation,
      projection: projection,
      assets: assets,
      isCurrent: current,
      onAction: (action) => unawaited(_confirmAction(action)),
    );
    _surface = surface;
    surface.state.addListener(_surfaceChanged);
    surface.diagnosticRevision.addListener(_surfaceChanged);
    final accepted = await surface.attach(viewId);
    if (!mounted || !identical(surface, _surface)) return;
    if (!accepted) {
      setState(() => _failure = surface.failure ?? CompatibilityIssue.failed);
    } else if (surface.state.value == CompatibilitySurfaceState.ready) {
      _surfaceChanged();
    }
  }

  bool _ownsAction(ChatSession session, CompatibilityAction action) {
    final frame = action.frame;
    try {
      if (action.kind == CompatibilityActionKind.continueReply) {
        final turn = session.turns.lastOrNull;
        if (turn == null ||
            frame.messageId != _identifier(ChatDisplayText.replyKey(session.id, turn.id))) {
          return false;
        }
      }
      return _project(session).frames.any((shown) =>
          shown.messageId == frame.messageId && shown.selection == frame.selection &&
          shown.document == frame.document);
    } on CompatibilityException {
      return false;
    }
  }

  Future<void> _confirmAction(CompatibilityAction action) async {
    if (!mounted || !_enabled || _confirmingAction) return;
    final chat = widget.chat;
    final session = chat.currentSession;
    final settings = chat.captureSettings();
    if (session == null || settings == null || !_ownsAction(session, action)) return;
    final continuing = action.kind == CompatibilityActionKind.continueReply;
    if (!(continuing ? chat.canContinueLast : chat.canSend)) {
      _actionNotice(continuing ? '当前回复无法续写' : '当前无法发送回复');
      return;
    }

    final route = ModalRoute.of(context);
    _confirmingAction = true;
    try {
      final text = await confirmChatCardAction(context, action);
      if (text == null || !mounted || !_foreground || !(route?.isCurrent ?? true) ||
          !identical(chat, widget.chat) || !chat.isSettingsCurrent(settings)) return;
      // 确认层弹出时原卡片视图会暂停。分辨来源凭当前正文/版本，不沿用已卸载的视图租约。
      if (!_ownsAction(session, action)) {
        _actionNotice('卡片已变化，请重新选择');
        return;
      }
      final accepted = continuing ? chat.continueLast() : chat.send(text);
      if (!accepted) {
        _actionNotice(continuing ? '当前回复无法续写' : '当前无法发送回复');
        return;
      }
      // 真实楼层、流式正文、停止和重试沿用原生会话，不把结果回填成 HTML 或执行脚本。
      setState(() {
        _cards = false;
        _dropSurface();
      });
    } finally {
      _confirmingAction = false;
    }
  }

  void _actionNotice(String text) => ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(text)));

  void _surfaceChanged() {
    final surface = _surface;
    if (!mounted || surface == null) return;
    if (surface.state.value == CompatibilitySurfaceState.ready) {
      if (_viewport case final height?) {
        unawaited(surface.setViewportHeight(height));
      }
      if (_projection case final projection?) {
        unawaited(surface.replaceProjection(projection));
      }
    }
    setState(() => _failure = surface.failure);
  }

  void _dropSurface() {
    _activation++;
    final surface = _surface;
    _surface = null;
    if (surface != null) {
      surface.state.removeListener(_surfaceChanged);
      surface.diagnosticRevision.removeListener(_surfaceChanged);
      surface.dispose();
    }
  }

  void _retry() => setState(() {
    _dropSurface();
    _failure = null;
    _capture();
  });

  void _toggle() => setState(() {
    _cards = !_cards;
    if (!_cards) _dropSurface();
  });

  @override
  void dispose() {
    _refreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.chat.removeListener(_schedule);
    widget.display?.removeListener(_schedule);
    _dropSurface();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active || (!_hasCandidates && !_cards)) return widget.fallback;
    final issue = _failure;
    final diagnostics = _surface?.documents
        .expand((document) => document.issues.map((issue) =>
            CompatibilityDiagnostic(messageId: document.messageId, issue: issue)))
        .toList() ?? const <CompatibilityDiagnostic>[];
    return Column(
      children: [
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(onPressed: _toggle,
            child: Text(_cards ? '返回正文' : '卡片')),
        ),
        if (_cards && (issue != null || diagnostics.isNotEmpty))
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 8, 4),
            child: Row(children: [
              Expanded(child: Text(
                issue != null ? switch (issue) {
                  CompatibilityIssue.inputTooLarge => '卡片文档过大',
                  CompatibilityIssue.unavailable => '当前设备无法显示卡片',
                  CompatibilityIssue.rendererGone => '卡片渲染已中断',
                  _ => '卡片暂时无法显示',
                } : diagnostics.first.label,
                style: Theme.of(context).textTheme.bodySmall,
              )),
              TextButton(onPressed: _retry, child: const Text('重试')),
            ]),
          ),
        Expanded(
          child: !_enabled ? widget.fallback : LayoutBuilder(
            builder: (context, constraints) {
              final activation = _activation;
              final height = constraints.maxHeight.clamp(1.0, 8192.0).toDouble();
              if (_viewport != height) {
                _viewport = height;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _enabled && activation == _activation) {
                    unawaited(_surface?.setViewportHeight(height));
                  }
                });
              }
              return AndroidView(
                key: ValueKey(activation),
                viewType: compatibilitySurfaceViewType,
                onPlatformViewCreated: (id) => _attach(id, activation),
                gestureRecognizers: {
                  Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
