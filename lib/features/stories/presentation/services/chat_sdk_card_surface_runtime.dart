// 将已注册的 SDK 卡片运行时适配到现有 ChatCardSurfaceRuntime 保活链。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_extension_views.dart';

import '../widgets/chat_inline_card_scope.dart';
import '../widgets/chat_markdown_body.dart';
import 'chat_card_surface_runtime.dart';
import 'chat_conversation_sandbox.dart';
import 'chat_sandbox_document_source.dart';

import 'package:nyx/features/stories/presentation/plugin_host/chat_native_plugin_host.dart';

/// SDK 运行时表面适配器保持稳定身份，宿主变化只替换其当前 registry。
final class ChatSdkCardSurfaceRuntime implements ChatCardSurfaceRuntime {
  ChatSdkCardSurfaceRuntime({PluginMarkdownBuilder? markdown})
    : _markdown = markdown ?? ((context, text) => ChatMarkdownBody(text));

  final PluginMarkdownBuilder _markdown;
  ChatNativePluginHost? _host;

  void updateHost(ChatNativePluginHost? host) => _host = host;

  @override
  String get pluginId => 'nyx-sdk-card-runtime-surface';

  @override
  Set<String> get protocols {
    final host = _host;
    if (host == null || !host.isCurrent) return const {};
    return {
      for (final item in host.registry.cardRuntimes)
        if (item.value is NyxCardRuntimeSurface) ...item.value.protocols,
    };
  }

  @override
  Widget buildSurface(ChatCardSurfaceRequest request) =>
      _ChatSdkCardSurfaceView(
        request: request,
        host: _host,
        markdown: _markdown,
      );

  @override
  Widget buildPool(ChatCardSurfacePoolRequest request) =>
      _ChatSdkCardSurfaceView(
        request: ChatCardSurfaceRequest(
          chat: request.chat,
          fallback: const SizedBox.shrink(),
          nativeHost: request.nativeHost,
          characters: request.characters,
          active: request.active,
          display: request.display,
        ),
        host: _host,
        markdown: _markdown,
        pool: request,
      );
}

final class _ChatSdkCardSurfaceView extends StatefulWidget {
  const _ChatSdkCardSurfaceView({
    required this.request,
    required this.host,
    required this.markdown,
    this.pool,
  });

  final ChatCardSurfaceRequest request;
  final ChatNativePluginHost? host;
  final PluginMarkdownBuilder markdown;
  final ChatCardSurfacePoolRequest? pool;

  @override
  State<_ChatSdkCardSurfaceView> createState() =>
      _ChatSdkCardSurfaceViewState();
}

final class _ChatSdkCardSurfaceViewState extends State<_ChatSdkCardSurfaceView>
    implements ChatCardSurfaceSessionHandle {
  StreamSubscription<int>? _changes;
  NyxRenderedContent? _content;
  ChatNativePluginHost? _boundHost;
  NyxCardRuntimeRequest? _boundRequest;
  String? _pluginId;
  Object? _runtime;
  Object? _registrationToken;
  int _generation = 0;
  bool _released = false;
  bool _loading = false;
  bool _failed = false;
  Completer<void>? _surfaceRequest;
  NyxRenderedContent? _convertedContent;
  NyxRenderedContent? _convertedFrom;
  NyxRenderedContent? _fallbackContent;
  String? _surfaceTriggerText;
  bool _surfaceTriggerCachedValue = false;

  @override
  void initState() {
    super.initState();
    widget.request.chat.addListener(_load);
    _bindRegistry();
    widget.pool?.onHandle(this);
    _load();
  }

  @override
  void releaseAll() {
    if (_released) return;
    _released = true;
    _clear();
  }

  @override
  void dispose() {
    _released = true;
    _generation++;
    _revokeSurfaceRequest();
    widget.request.chat.removeListener(_load);
    unawaited(_changes?.cancel());
    super.dispose();
  }

  @override
  void didUpdateWidget(_ChatSdkCardSurfaceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.request.chat, widget.request.chat)) {
      oldWidget.request.chat.removeListener(_load);
      widget.request.chat.addListener(_load);
    }
    if (!identical(oldWidget.host, widget.host)) _bindRegistry();
    if (!identical(oldWidget.pool, widget.pool) ||
        oldWidget.pool?.onHandle != widget.pool?.onHandle) {
      widget.pool?.onHandle(this);
    }
    // chat 是可变宿主，不能通过 oldWidget.chat.currentSession 比较旧身份。
    _load();
  }

  void _bindRegistry() {
    unawaited(_changes?.cancel());
    _changes = widget.host?.registry.changes.listen((_) => _load());
  }

  NyxCardRuntimeRequest? _request() {
    final session = widget.request.chat.currentSession;
    if (session == null ||
        (widget.request.targetSessionId != null &&
            session.id != widget.request.targetSessionId)) {
      return null;
    }
    return chatCardRuntimeRequest(session);
  }

  bool _sameRequest(NyxCardRuntimeRequest? a, NyxCardRuntimeRequest? b) =>
      a != null &&
      b != null &&
      a.cardId == b.cardId &&
      a.protocol == b.protocol &&
      a.requires == b.requires;

  void _revokeSurfaceRequest() {
    final request = _surfaceRequest;
    _surfaceRequest = null;
    if (request != null && !request.isCompleted) request.complete();
  }

  void _clear() {
    _generation++;
    _revokeSurfaceRequest();
    _loading = false;
    _failed = false;
    _boundHost = null;
    _boundRequest = null;
    _runtime = null;
    _registrationToken = null;
    _pluginId = null;
    _convertedContent = null;
    _convertedFrom = null;
    _fallbackContent = null;
    _surfaceTriggerText = null;
    _surfaceTriggerCachedValue = false;
    if (_content != null && mounted) {
      setState(() => _content = null);
    } else {
      _content = null;
    }
  }

  bool _hasConversationSurfaceTrigger(NyxCardRuntimeRequest? request) {
    final session = widget.request.chat.currentSession;
    if (request == null ||
        session == null ||
        session.id != _boundHost?.sessionId ||
        session.character.id != request.cardId ||
        session.character.runtimeProtocolId != request.protocol) {
      return false;
    }
    final text = latestConversationSurfaceText(
      session,
      streamOverride: widget.request.chat.deferredPresentationStream(
        session.id,
      ),
    );
    if (text == null) return false;
    if (_surfaceTriggerText != text) {
      _surfaceTriggerCachedValue = chatMessageHasConversationSurfaceTriggers(
        text,
      );
      _surfaceTriggerText = text;
    }
    return _surfaceTriggerCachedValue;
  }

  NyxRenderedContent? _contentForBuild(
    NyxRenderedContent? content,
    NyxCardRuntimeRequest? request, {
    required bool conversationSurfaceTriggered,
  }) {
    if (_loading || !conversationSurfaceTriggered || request == null) {
      return content;
    }
    if (content is NyxScriptSandboxContent) {
      final document = content.document;
      if (document.protocol != request.protocol ||
          document.useConversationDocuments) {
        return content;
      }
      final cached = _convertedContent;
      if (identical(_convertedFrom, content) && cached != null) return cached;
      final converted = NyxScriptSandboxContent(
        NyxScriptSandboxDocument(
          protocol: document.protocol,
          html: document.html,
          useConversationDocuments: true,
          staticFallback: document.staticFallback,
          bridgeScript: document.bridgeScript,
          initialDataJson: document.initialDataJson,
          externalResourcesEnabled: document.externalResourcesEnabled,
          backgroundScripts: document.backgroundScripts,
        ),
      );
      _convertedFrom = content;
      _convertedContent = converted;
      return converted;
    }
    final cached = _fallbackContent;
    if (cached is NyxScriptSandboxContent &&
        cached.document.protocol == request.protocol) {
      return cached;
    }
    final fallback = NyxScriptSandboxContent(
      NyxScriptSandboxDocument(
        protocol: request.protocol,
        useConversationDocuments: true,
        staticFallback: true,
        externalResourcesEnabled: true,
      ),
    );
    _fallbackContent = fallback;
    return fallback;
  }

  void _load() {
    if (!mounted) return;
    final host = widget.host;
    final request = _request();
    if (_released ||
        !widget.request.active ||
        host == null ||
        !host.isCurrent ||
        request == null ||
        host.sessionId != widget.request.chat.currentSession?.id) {
      _clear();
      return;
    }
    final resolution = host.registry.cardRuntimeFor(request);
    final runtime = resolution?.runtime;
    final token = resolution?.registrationToken;
    if (runtime is! NyxCardRuntimeSurface || token == null) {
      _clear();
      return;
    }
    // 会话内容变化由 ChatConversationSandbox 就地更新投影；重建表面会撤销
    // 卡片自身仍在进行的请求（例如提交后的变量写入与生成）。
    final same =
        identical(_boundHost, host) &&
        _sameRequest(_boundRequest, request) &&
        identical(_runtime, runtime) &&
        identical(_registrationToken, token);
    if (same && (_loading || _content != null || _failed)) return;
    _clear();
    _boundHost = host;
    _boundRequest = request;
    _runtime = runtime;
    _registrationToken = token;
    _pluginId = resolution!.pluginId;
    _loading = true;
    _failed = false;
    unawaited(_build(_generation, host, request, runtime, token));
  }

  bool _current(
    int generation,
    ChatNativePluginHost host,
    NyxCardRuntimeRequest request,
    Object runtime,
    Object token,
  ) {
    if (!mounted ||
        _released ||
        !widget.request.active ||
        generation != _generation ||
        !host.isCurrent ||
        !identical(widget.host, host) ||
        widget.request.chat.currentSession?.id != host.sessionId ||
        !_sameRequest(_request(), request)) {
      return false;
    }
    final resolution = host.registry.cardRuntimeFor(request);
    return identical(resolution?.runtime, runtime) &&
        identical(resolution?.registrationToken, token);
  }

  static const _maxBuildRetries = 2;

  Future<void> _build(
    int generation,
    ChatNativePluginHost host,
    NyxCardRuntimeRequest request,
    NyxCardRuntimeSurface runtime,
    Object token,
  ) async {
    for (var attempt = 0; attempt <= _maxBuildRetries; attempt++) {
      if (!_current(generation, host, request, runtime, token)) return;
      final ended = Completer<void>();
      _surfaceRequest = ended;
      var phase = 'attach';
      bool current() =>
          identical(_surfaceRequest, ended) &&
          !ended.isCompleted &&
          _current(generation, host, request, runtime, token);
      NyxRenderedContent? content;
      Object? failure;
      try {
        await host.attachCardRuntime(request);
        if (!current()) return;
        phase = 'surface';
        content = await runtime.buildSurface(
          NyxCardRuntimeRequest(
            cardId: request.cardId,
            protocol: request.protocol,
            requires: request.requires,
            isCurrent: current,
            revoked: ended.future,
          ),
        );
      } on Object catch (error) {
        failure = error;
        debugPrint(
          '[NyxCardSurface] build failed attempt=${attempt + 1}/${_maxBuildRetries + 1} '
          'phase=$phase error=$error',
        );
      } finally {
        if (identical(_surfaceRequest, ended)) _surfaceRequest = null;
        if (!ended.isCompleted) ended.complete();
      }
      if (!_current(generation, host, request, runtime, token)) return;
      if (failure == null) {
        setState(() {
          _loading = false;
          _content = content;
        });
        return;
      }
      if (attempt < _maxBuildRetries) {
        await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
        continue;
      }
      if (generation == _generation && mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget buildConversation(
      BuildContext context,
      ChatInlineCardBinding binding,
    ) =>
        widget.pool?.builder(context, binding) ??
        ChatInlineCompatibilityScope(
          messageKey: binding.messageKey,
          card: binding.card,
          segment: binding.segment == null
              ? null
              : (
                  start: binding.segment!.start,
                  end: binding.segment!.end,
                  frameIndex: binding.segment!.frameIndex,
                ),
          segments: [
            for (final slot in binding.segments)
              (
                start: slot.segment.start,
                end: slot.segment.end,
                frameIndex: slot.segment.frameIndex,
                card: slot.card,
              ),
          ],
          isHistoricalMessage: binding.isHistoricalMessage,
          canLoadMessage: binding.canLoadMessage,
          onLoadMessage: binding.onLoadMessage,
          onReturnToLatest: binding.onReturnToLatest,
          child: widget.request.fallback,
        );
    final content = _content;
    final host = _boundHost;
    final request = _boundRequest;
    final runtime = _runtime;
    final token = _registrationToken;
    final generation = _generation;
    final pluginId = _pluginId;
    final conversationSurfaceTriggered = _hasConversationSurfaceTrigger(
      request,
    );
    final effectiveContent = _contentForBuild(
      content,
      request,
      conversationSurfaceTriggered: conversationSurfaceTriggered,
    );
    final current =
        effectiveContent != null &&
        host != null &&
        request != null &&
        runtime != null &&
        token != null &&
        pluginId != null &&
        _current(generation, host, request, runtime, token);
    if (!current) {
      final session = widget.request.chat.currentSession;
      // 原生卡在会话内没有状态栏/前端文档时不需要遮罩等待插件表面；
      // 有前端文档的原生卡和酒馆卡才在表面构建期间显示加载遮罩，避免普通原生卡进会话白屏转圈。
      final needsSurfaceLoadingGate =
          session == null ||
          session.character.runtimeProtocolId !=
              CharacterCard.nativeRuntimeProtocol ||
          projectChatSandboxDocuments(
                session,
                display: widget.request.display,
                streamOverride: widget.request.chat.deferredPresentationStream(
                  session.id,
                ),
              ).messageKey !=
              null;
      final loading =
          _loading &&
          needsSurfaceLoadingGate &&
          _boundHost != null &&
          _boundRequest != null &&
          _runtime != null &&
          _registrationToken != null &&
          _content == null;
      return buildConversation(context, (
        sessionId: null,
        messageKey: null,
        card: null,
        segment: null,
        segments: const [],
        loading: loading,
        isHistoricalMessage: false,
        canLoadMessage: null,
        onLoadMessage: null,
        onReturnToLatest: null,
      ));
    }
    bool isCurrent() => _current(generation, host, request, runtime, token);
    if (effectiveContent case NyxScriptSandboxContent(:final document)
        when document.useConversationDocuments) {
      if (document.protocol != request.protocol) {
        return buildConversation(context, emptyChatInlineCardBinding);
      }
      final packages = host.packages;
      final isBundledRuntime =
          packages is PluginInstallationRepository &&
          packages.installedSnapshot.any(
            (item) =>
                item.manifest.id == pluginId &&
                item.source == PluginSource.appProvided,
          );
      return ChatConversationSandbox(
        key: ObjectKey(token),
        request: widget.request,
        registry: host.registry,
        pluginId: pluginId,
        cardId: request.cardId,
        document: document,
        isCurrent: isCurrent,
        buildConversation: buildConversation,
        inlineMessageFilter: conversationSurfaceTriggered
            ? null
            : widget.pool?.inlineMessageFilter,
        autoAuthorized: isBundledRuntime,
      );
    }
    return buildPluginContent(
      context,
      effectiveContent,
      widget.markdown,
      registry: host.registry,
      pluginId: pluginId,
      cardId: request.cardId,
      protocol: request.protocol,
      isCurrent: isCurrent,
    );
  }
}
