// 显示当前会话的离线卡片，并把用户确认的回复或续写交给聊天宿主。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/compatibility/compatibility_action.dart';
import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_failure.dart';
import 'package:nyx/core/platform/compatibility/compatibility_projection.dart';
import 'package:nyx/core/platform/compatibility/compatibility_surface.dart';
import 'package:nyx/core/platform/compatibility/frontend_document_detector.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/services/character_script_inventory.dart';
import 'package:nyx/features/tavern_kernel/data/services/jsr_compat_bridge_script.dart';

import '../../domain/models/chat_message_visibility.dart';
import '../services/chat_card_script_host.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/variables/variable_address.dart';
import '../../domain/variables/variable_snapshot.dart';
import '../view_models/chat_card_assets.dart';
import '../view_models/chat_card_dependencies.dart';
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
  final ChatCompatibilityVariables? Function(ChatSession, Set<String>)?
  readVariables;
  final VariableSnapshot? variables;

  /// key 为 ChatDisplayText 的稳定消息 key；地址须与真实当前 swipe 对应。
  final Map<String, VariableAddress> messageVariables;
  final int renderDepth;

  @override
  State<ChatCompatibilitySurface> createState() =>
      _ChatCompatibilitySurfaceState();
}

class _ChatCompatibilitySurfaceState extends State<ChatCompatibilitySurface>
    with WidgetsBindingObserver {
  CompatibilitySurface? _surface;
  ChatCardScriptHost? _scriptHost;
  int? _attachingActivation;
  CompatibilityAssets? _dependencyAssets;
  List<String>? _dependencyDocuments;
  ChatCardDependencies? _dependencies;
  int _dependencyScan = 0;
  CompatibilityProjection? _projection;
  CompatibilityIssue? _failure;
  String? _sessionId;
  Timer? _refreshTimer;
  String? _promptedSessionId;
  int _activation = 0;
  bool _cards = false;
  bool _scripts = false;
  bool _authorizingScripts = false;
  bool _foreground = true;
  bool _hasCandidates = false;
  bool _confirmingAction = false;
  double? _viewport;

  static final _scriptTag = RegExp(r'<script\b', caseSensitive: false);

  bool get _enabled =>
      widget.active &&
      _foreground &&
      _cards &&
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
      _scripts = false;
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
      if (!_hasCandidates) {
        _cards = false;
      } else if (!_cards && _promptedSessionId != session.id) {
        _promptedSessionId = session.id;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_promptBuiltInView(session.id));
        });
      }
    } on CompatibilityException catch (error) {
      _projection = null;
      _failure = error.issue;
      _hasCandidates = true;
    }
    if (!_enabled) {
      _dropSurface();
      return;
    }
    _refreshDependencies(session);
    if (_surface case final surface?) {
      final projection = _projection!;
      unawaited(
        surface.replaceProjection(projection).then((accepted) {
          if (!mounted || !identical(surface, _surface)) return;
          if (accepted) {
            unawaited(surface.syncScriptState());
            return;
          }
          setState(
            () => _failure = surface.failure ?? CompatibilityIssue.failed,
          );
        }),
      );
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
      for (final line in lines.skip(
        lines.length > depth ? lines.length - depth : 0,
      ))
        (
          key: line.key,
          swipe: line.swipe,
          text: !line.visible
              ? ''
              : widget.display?.of(line.key, line.text) ?? line.text,
        ),
    ];
    final documents = <String, List<String>>{};
    for (final line in recent) {
      if (!line.text.contains('<')) continue;
      final blocks = detectFrontendDocuments(
        line.text,
        extractFromMessage: true,
      );
      if (blocks.isNotEmpty) documents[line.key] = blocks;
    }
    final scoped = _scripts || documents.isEmpty
        ? null
        : widget.readVariables?.call(session, documents.keys.toSet());
    final stream = session.messageStream;
    final messageIds = <String, String>{
      ChatDisplayText.openingKey(session.id): ?stream.openingMessageId,
      for (final link in stream.turnLinks) ...{
        ChatDisplayText.userKey(session.id, link.state.id): link.userMessageId,
        ChatDisplayText.replyKey(session.id, link.state.id):
            link.assistantMessageId,
      },
    };
    final selectedSwipes = {
      for (final record in stream.messages) record.id: record.swipeId,
    };
    return CompatibilityProjection(
      renderDepth: widget.renderDepth,
      messages: [
        for (final line in recent)
          if (documents[line.key] case final blocks?)
            _message(
              line.key,
              selectedSwipes[messageIds[line.key]] ?? line.swipe,
              blocks,
              _scripts
                  ? const {}
                  : _tables(
                      session,
                      line.key,
                      selectedSwipes[messageIds[line.key]] ?? line.swipe,
                      scoped,
                    ),
              messageIndex: switch (messageIds[line.key]) {
                final id? => switch (stream.indexOfId(id)) {
                  final index when index >= 0 => index,
                  _ => null,
                },
                null => null,
              },
            ),
      ],
    );
  }

  CompatibilityMessage _message(
    String key,
    int swipe,
    List<String> documents,
    Map<String, Map<String, Object?>> tables, {
    int? messageIndex,
  }) {
    final id = _identifier(key);
    try {
      return CompatibilityMessage(
        id: id,
        selection: swipe,
        messageIndex: messageIndex,
        text: documents.first,
        documents: documents,
        variables: tables,
      );
    } on CompatibilityException catch (failure) {
      if (tables.isEmpty || failure.issue != CompatibilityIssue.inputTooLarge) {
        rethrow;
      }
      // Variables have stricter renderer limits than persistent storage.
      // Keep the offline document usable without an oversized projection.
      return CompatibilityMessage(
        id: id,
        selection: swipe,
        messageIndex: messageIndex,
        text: documents.first,
        documents: documents,
      );
    }
  }

  Map<String, Map<String, Object?>> _tables(
    ChatSession session,
    String key,
    int swipe,
    ChatCompatibilityVariables? scoped,
  ) {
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
    if (address != null &&
        address.scope == VariableScope.message &&
        address.ownerId == session.id &&
        address.swipeId == swipe) {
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
    bool current() =>
        mounted &&
        _enabled &&
        _activation == activation &&
        identical(chat, widget.chat) &&
        identical(session, chat.currentSession);
    if (!current() || _surface != null || _attachingActivation == activation) {
      return;
    }
    _attachingActivation = activation;
    try {
      await _attachCurrent(viewId, chat, session, current);
    } finally {
      if (_attachingActivation == activation) _attachingActivation = null;
    }
  }

  Future<void> _attachCurrent(
    int viewId,
    ChatViewModel chat,
    ChatSession session,
    bool Function() current,
  ) async {
    final assets = await loadChatCardAssets(
      widget.characters,
      session.character,
    );
    if (!current() || _surface != null) return;
    final scriptHost = _scripts
        ? ChatCardScriptHost(
            chat: chat,
            isCurrent: current,
            isAuthorized: () => _scripts && _cards,
            onResourcesChanged: () {
              if (!current()) return;
              setState(() {
                _scripts = false;
                _dropSurface();
                _capture();
              });
            },
          )
        : null;
    _scriptHost = scriptHost;
    _dependencyAssets = assets;
    _refreshDependencies(session);
    await scriptHost?.prepareWorldbooks();
    final projection = _projection;
    if (!current() || projection == null || _surface != null) {
      scriptHost?.dispose();
      return;
    }
    var backgroundScripts = const <String>[];
    if (_scripts && widget.characters is CharacterPublicDataRepository) {
      try {
        final data = await (widget.characters as CharacterPublicDataRepository)
            .loadPublicData(session.character.id)
            .timeout(chatCardDependencyMetadataTimeout);
        if (data != null && data.containsKey('extensions')) {
          final inventory = CharacterScriptInventory.extract({
            'extensions': data['extensions'],
          }, cardId: session.character.id);
          backgroundScripts = [
            for (final script in inventory.scripts)
              if (script.effectivelyEnabled) script.content,
          ];
          if (backgroundScripts.length > 8) {
            backgroundScripts = backgroundScripts.sublist(0, 8);
          }
        }
      } catch (_) {}
    }
    if (!current() || projection == null || _surface != null) {
      scriptHost?.dispose();
      return;
    }
    final activation = _activation;
    final surface = CompatibilitySurface(
      sessionId: session.id,
      epoch: activation,
      projection: projection,
      assets: assets,
      externalResourcesEnabled: _scripts,
      backgroundScripts: backgroundScripts,
      isCurrent: current,
      onAction: (action) => unawaited(_confirmAction(action)),
      buildBridgeScript: scriptHost == null
          ? null
          : () => const JsrCompatBridgeScript().generate(
              initialState: scriptHost.snapshot(),
              hostCapabilities: JsrCompatBridgeScript.cardHostCapabilities,
            ),
      readScriptState: scriptHost?.snapshot,
      onLeasedScriptRequest: scriptHost == null
          ? null
          : (frame, documentId, method, params, lease) =>
                scriptHost.dispatchTrusted(
                  method,
                  params,
                  request: ChatCardScriptRequestContext.fromLease(
                    messageIndex: frame.messageIndex!,
                    lease: lease,
                  ),
                ),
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
            frame.sourceMessageId !=
                _identifier(ChatDisplayText.replyKey(session.id, turn.id))) {
          return false;
        }
      }
      return _project(session).frames.any(frame.sameAs);
    } on CompatibilityException {
      return false;
    }
  }

  Future<void> _confirmAction(CompatibilityAction action) async {
    if (!mounted || !_enabled || _confirmingAction) return;
    final chat = widget.chat;
    final session = chat.currentSession;
    final settings = chat.captureSettings();
    if (session == null || settings == null || !_ownsAction(session, action)) {
      return;
    }
    final continuing = action.kind == CompatibilityActionKind.continueReply;
    if (!(continuing ? chat.canContinueLast : chat.canSend)) {
      _actionNotice(continuing ? '当前回复无法续写' : '当前无法发送回复');
      return;
    }

    final route = ModalRoute.of(context);
    _confirmingAction = true;
    try {
      final text = await confirmChatCardAction(context, action);
      if (text == null ||
          !mounted ||
          !_foreground ||
          !(route?.isCurrent ?? true) ||
          !identical(chat, widget.chat) ||
          !chat.isSettingsCurrent(settings)) {
        return;
      }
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

  void _actionNotice(String text) =>
      ScaffoldMessenger.maybeOf(context)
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

  void _refreshDependencies(ChatSession session) {
    final assets = _dependencyAssets;
    final projection = _projection;
    if (assets == null || projection == null) return;
    final documents = [for (final frame in projection.frames) frame.document];
    if (listEquals(documents, _dependencyDocuments)) return;
    _dependencyDocuments = documents;
    _dependencies = null;
    final scan = ++_dependencyScan;
    unawaited(
      Future<void>(() async {
        if (!mounted || scan != _dependencyScan) return;
        final report = await inspectChatCardDependencies(
          projection: projection,
          assets: assets,
          character: session.character,
          repository: widget.characters,
        );
        if (!mounted ||
            scan != _dependencyScan ||
            !identical(session, widget.chat.currentSession)) {
          return;
        }
        setState(() => _dependencies = report);
      }),
    );
  }

  Future<void> _showDependencyDetails(
    ChatCardDependencies report,
  ) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('卡片依赖检查'),
      content: SingleChildScrollView(
        child: Text(
          [
            '外链被阻止：${report.blockedCount}',
            '缺少离线映射：${report.missingCount}',
            '不支持的引用：${report.rejectedCount}',
            if (report.scriptInventoryStatus ==
                ChatCardScriptInventoryStatus.read)
              '后台脚本：${report.backgroundScriptCount}（卡内标记启用 ${report.enabledScriptCount}）',
            for (final notice in report.notices) notice.label,
          ].join('\n'),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );

  void _dropSurface() {
    _activation++;
    _dependencyScan++;
    _dependencyAssets = null;
    _dependencyDocuments = null;
    _dependencies = null;
    _scriptHost?.dispose();
    _scriptHost = null;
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
    if (!_cards) {
      _scripts = false;
      _capture();
    }
  });

  Future<void> _promptBuiltInView(String sessionId) async {
    final chat = widget.chat;
    final token = chat.captureSettings();
    if (_authorizingScripts ||
        token == null ||
        !mounted ||
        !_foreground ||
        _sessionId != sessionId ||
        _cards) {
      return;
    }
    _authorizingScripts = true;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('启用卡片内置视图？'),
          content: const Text(
            '该对话包含卡片内置交互视图，可能依赖外部 HTTPS 资源与脚本。允许后将直接进入兼容模式；拒绝则保持原生阅读模式。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保持原生'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('允许并进入'),
            ),
          ],
        ),
      );
      if (accepted != true ||
          !mounted ||
          !_foreground ||
          _sessionId != sessionId ||
          !identical(chat, widget.chat) ||
          !chat.isSettingsCurrent(token)) {
        return;
      }
      setState(() {
        _cards = true;
        _scripts = true;
        _dropSurface();
        _capture();
      });
    } finally {
      _authorizingScripts = false;
    }
  }
  Future<void> _toggleScripts() async {
    if (_scripts) {
      setState(() {
        _scripts = false;
        _dropSurface();
        _capture();
      });

      return;
    }
    final chat = widget.chat;
    final token = chat.captureSettings();
    if (_authorizingScripts || token == null) return;
    _authorizingScripts = true;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('运行此卡片的脚本与外链资源？'),
          content: const Text('脚本可读取当前对话和变量，并请求修改会话内容；同时将允许加载卡片所需的 HTTPS 外部样式、图片与脚本资源。仅在此卡片视图开启时生效。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('运行脚本'),
            ),
          ],
        ),
      );
      if (accepted != true ||
          !mounted ||
          !_foreground ||
          !_cards ||
          !identical(chat, widget.chat) ||
          !chat.isSettingsCurrent(token)) {
        return;
      }
      setState(() {
        _scripts = true;
        _dropSurface();
        _capture();
      });
    } finally {
      _authorizingScripts = false;
    }
  }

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
    final report = _dependencies;
    final diagnostics =
        _surface?.documents
            .expand(
              (document) => document.issues.map(
                (issue) => CompatibilityDiagnostic(
                  messageId: document.messageId,
                  issue: issue,
                ),
              ),
            )
            .toList() ??
        const <CompatibilityDiagnostic>[];
    final scriptsPaused =
        !_scripts &&
        diagnostics.any(
          (diagnostic) =>
              diagnostic.issue ==
              CompatibilityDocumentIssue.unsupportedDocument,
        ) &&
        (_projection?.frames.any(
              (frame) => RegExp(
                r'<script\b',
                caseSensitive: false,
              ).hasMatch(frame.document),
            ) ??
            false);
    final visibleDiagnostics = scriptsPaused
        ? diagnostics
              .where(
                (diagnostic) =>
                    diagnostic.issue !=
                    CompatibilityDocumentIssue.unsupportedDocument,
              )
              .toList(growable: false)
        : diagnostics;
    return Column(
      children: [
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Wrap(
            alignment: WrapAlignment.end,
            children: [
              if (_cards &&
                  !_scripts &&
                  _projection?.frames.any(
                        (frame) =>
                            frame.messageIndex != null &&
                            _scriptTag.hasMatch(frame.document),
                      ) ==
                      true &&
                  defaultTargetPlatform == TargetPlatform.android)
                TextButton(
                  onPressed: _toggleScripts,
                  child: const Text('开启卡片脚本'),
                ),
              TextButton(
                onPressed: _toggle,
                child: Text(_cards ? (_scripts ? '返回原生' : '返回正文') : '卡片'),
              ),
            ],
          ),
        ),
        if (!_cards && _hasCandidates)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
            child: Card(
              margin: EdgeInsets.zero,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Theme.of(context).dividerColor),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.web_asset_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '发现 HTML 卡片',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '可在聊天内展开离线卡片预览，或保持原生正文阅读。',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 10),
                          FilledButton.icon(
                            onPressed: _toggle,
                            icon: const Icon(Icons.open_in_full_rounded),
                            label: const Text('展开卡片视图'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_cards && scriptsPaused)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
            child: Card(
              margin: EdgeInsets.zero,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Theme.of(context).dividerColor),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '当前为离线预览，未运行卡片脚本。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_cards && !_scripts && report != null)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              key: const Key('card-dependency-details'),
              onPressed: () => _showDependencyDetails(report),
              icon: Icon(
                report.hasUnavailableDependencies ||
                        report.backgroundScriptCount > 0
                    ? Icons.warning_amber_rounded
                    : Icons.info_outline_rounded,
                size: 18,
              ),
              label: Text(
                report.hasUnavailableDependencies
                    ? '查看缺失依赖'
                    : report.backgroundScriptCount > 0
                    ? '查看后台脚本'
                    : '依赖检查',
              ),
            ),
          ),
        if (_cards && (issue != null || (!_scripts && visibleDiagnostics.isNotEmpty)))
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    issue != null
                        ? switch (issue) {
                            CompatibilityIssue.inputTooLarge =>
                              '卡片超出预览预算（单文档 ${compatibilityMaxMessageBytes ~/ 1024} KiB，最多 16 个文档、合计 1 MiB），请返回正文阅读。',
                            CompatibilityIssue.unavailable => '当前设备无法显示卡片',
                            CompatibilityIssue.rendererGone => '卡片渲染已中断',
                            _ => '卡片暂时无法显示',
                          }
                        : visibleDiagnostics.first.label,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (issue != CompatibilityIssue.inputTooLarge)
                  TextButton(onPressed: _retry, child: const Text('重试')),
              ],
            ),
          ),
        Expanded(
          child: !_enabled || issue != null
              ? widget.fallback
              : Column(
                  children: [
                    Expanded(child: widget.fallback),
                    const Divider(height: 1),
                    Expanded(
                      child: LayoutBuilder(
                  builder: (context, constraints) {
                    final activation = _activation;
                    final height = constraints.maxHeight
                        .clamp(1.0, 8192.0)
                        .toDouble();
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
                        Factory<OneSequenceGestureRecognizer>(
                          () => EagerGestureRecognizer(),
                        ),
                      },
                    );
                  },
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
