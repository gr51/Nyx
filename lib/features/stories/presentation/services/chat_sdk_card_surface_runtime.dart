// 将已注册的 SDK 卡片运行时适配到现有 ChatCardSurfaceRuntime 保活链。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_extension_views.dart';

import '../widgets/chat_markdown_body.dart';
import 'chat_card_surface_runtime.dart';
import 'chat_native_plugin_host.dart';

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
      _ChatSdkCardSurfacePoolView(
        request: request,
        host: _host,
        markdown: _markdown,
      );
}

final class _ChatSdkCardSurfacePoolView extends StatelessWidget {
  const _ChatSdkCardSurfacePoolView({
    required this.request,
    required this.host,
    required this.markdown,
  });

  final ChatCardSurfacePoolRequest request;
  final ChatNativePluginHost? host;
  final PluginMarkdownBuilder markdown;

  @override
  Widget build(BuildContext context) {
    final fallback = request.builder(context, emptyChatInlineCardBinding);
    final session = request.chat.currentSession;
    if (session == null) return fallback;
    return _ChatSdkCardSurfaceView(
      request: ChatCardSurfaceRequest(
        chat: request.chat,
        fallback: fallback,
        characters: request.characters,
        active: request.active,
        display: request.display,
        readVariables: request.readVariables,
        storageRepository: request.storageRepository,
      ),
      host: host,
      markdown: markdown,
    );
  }
}

final class _ChatSdkCardSurfaceView extends StatefulWidget {
  const _ChatSdkCardSurfaceView({
    required this.request,
    required this.host,
    required this.markdown,
  });

  final ChatCardSurfaceRequest request;
  final ChatNativePluginHost? host;
  final PluginMarkdownBuilder markdown;

  @override
  State<_ChatSdkCardSurfaceView> createState() =>
      _ChatSdkCardSurfaceViewState();
}

final class _ChatSdkCardSurfaceViewState
    extends State<_ChatSdkCardSurfaceView> {
  StreamSubscription<int>? _changes;
  NyxRenderedContent? _content;
  Object? _runtime;
  Object? _registrationToken;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _bindRegistry();
    _load();
  }

  @override
  void dispose() {
    _changes?.cancel();
    _changes = null;
    super.dispose();
  }

  @override
  void didUpdateWidget(_ChatSdkCardSurfaceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.host, widget.host)) {
      _bindRegistry();
    }
    if (!identical(oldWidget.host, widget.host) ||
        oldWidget.request.chat.currentSession?.id !=
            widget.request.chat.currentSession?.id ||
        oldWidget.request.chat.currentSession?.character.runtimeProtocol !=
            widget.request.chat.currentSession?.character.runtimeProtocol) {
      _load();
    }
  }

  void _bindRegistry() {
    _changes?.cancel();
    _changes = widget.host?.registry.changes.listen((_) {
      if (mounted) _load();
    });
  }

  NyxCardRuntimeRequest? _request() {
    final session = widget.request.targetSessionId == null
        ? widget.request.chat.currentSession
        : widget.request.chat.sessions
              .where((item) => item.id == widget.request.targetSessionId)
              .firstOrNull;
    if (session == null) return null;
    const prefix = 'requires:';
    final requires = session.character.tags
        .where((tag) => tag.startsWith(prefix))
        .map((tag) => tag.substring(prefix.length).trim())
        .firstOrNull;
    return NyxCardRuntimeRequest(
      cardId: session.character.id,
      protocol: session.character.runtimeProtocol.name,
      requires: requires,
    );
  }

  void _load() {
    final generation = ++_generation;
    final host = widget.host;
    final request = _request();
    if (host == null || !host.isCurrent || request == null) {
      _runtime = null;
      _registrationToken = null;
      if (mounted && _content != null) setState(() => _content = null);
      return;
    }
    final resolution = host.registry.cardRuntimeFor(request);
    final runtime = resolution?.runtime;
    final token = resolution?.registrationToken;
    if (runtime is! NyxCardRuntimeSurface || token == null) {
      _runtime = null;
      _registrationToken = null;
      if (mounted && _content != null) setState(() => _content = null);
      return;
    }
    final runtimeChanged =
        !identical(_runtime, runtime) || !identical(_registrationToken, token);
    if (!runtimeChanged && _content != null) return;
    _runtime = runtime;
    _registrationToken = token;
    if (mounted && _content != null) setState(() => _content = null);
    unawaited(_build(generation, host, request, runtime, token));
  }

  Future<void> _build(
    int generation,
    ChatNativePluginHost host,
    NyxCardRuntimeRequest request,
    NyxCardRuntimeSurface runtime,
    Object token,
  ) async {
    final NyxRenderedContent? content;
    try {
      content = await runtime.buildSurface(request);
    } on Object {
      return;
    }
    if (!mounted ||
        generation != _generation ||
        !host.isCurrent ||
        !identical(widget.host, host) ||
        !identical(_runtime, runtime) ||
        !identical(_registrationToken, token)) {
      return;
    }
    final resolution = host.registry.cardRuntimeFor(request);
    if (!identical(resolution?.runtime, runtime) ||
        !identical(resolution?.registrationToken, token)) {
      return;
    }
    setState(() => _content = content);
  }

  @override
  Widget build(BuildContext context) {
    final content = _content;
    if (content == null) return widget.request.fallback;
    return buildPluginContent(context, content, widget.markdown);
  }
}
