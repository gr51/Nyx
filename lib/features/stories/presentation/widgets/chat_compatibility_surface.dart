// 将应用注入的卡片展示插件挂入聊天界面，按协议选择并统一释放旧表面。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';

import '../../domain/models/chat_session.dart';
import '../../domain/models/variable_address.dart';
import '../../domain/models/variable_snapshot.dart';
import '../../domain/repositories/card_storage_repository.dart';
import '../services/chat_card_session_host.dart';
import 'package:nyx/features/stories/presentation/plugin_host/chat_native_plugin_host.dart';
import '../services/chat_card_surface_runtime.dart';
import '../view_models/chat_display_text.dart';
import '../view_models/chat_variable_view.dart';

export '../services/chat_card_surface_runtime.dart';
export 'chat_inline_card_scope.dart';

String? _currentProtocol(ChatCardSessionHost chat) =>
    chat.currentSession?.character.runtimeProtocolId;

/// 单张卡片视图；没有匹配的已注入插件时保持原生正文。
class ChatCompatibilitySurface extends StatelessWidget {
  const ChatCompatibilitySurface({
    super.key,
    required this.chat,
    required this.fallback,
    this.runtimes = const [],
    this.characters,
    this.active = true,
    this.targetSessionId,
    this.inlineMounted = false,
    this.onInlineCardChanged,
    this.display,
    this.nativeHost,
    this.readVariables,
    this.variables,
    this.messageVariables = const {},
    this.storageRepository,
    this.modelConnectionRepository,
  });

  final ChatCardSessionHost chat;
  final Widget fallback;
  final List<ChatCardSurfaceRuntime> runtimes;
  final CharacterRepository? characters;
  final bool active;
  final String? targetSessionId;
  final bool inlineMounted;
  final void Function(String? messageKey, Widget? card)? onInlineCardChanged;
  final ChatDisplayText? display;
  final ChatNativePluginHost? nativeHost;
  final ChatCompatibilityVariables? Function(ChatSession, Set<String>)?
  readVariables;
  final VariableSnapshot? variables;
  final CardStorageRepository? storageRepository;
  final ModelConnectionRepository? modelConnectionRepository;
  final Map<String, VariableAddress> messageVariables;

  @override
  Widget build(BuildContext context) {
    final targetId = targetSessionId;
    final target = targetId == null
        ? chat.currentSession
        : chat.sessions.where((session) => session.id == targetId).firstOrNull;
    final runtime = resolveChatCardSurface(
      runtimes,
      target?.character.runtimeProtocolId,
    );
    if (runtime == null) return fallback;
    return runtime.buildSurface(
      ChatCardSurfaceRequest(
        chat: chat,
        fallback: fallback,
        nativeHost: nativeHost,
        characters: characters,
        active: active,
        targetSessionId: targetSessionId,
        inlineMounted: inlineMounted,
        onInlineCardChanged: onInlineCardChanged,
        display: display,
        readVariables: readVariables,
        variables: variables,
        messageVariables: messageVariables,
        storageRepository: storageRepository,
        modelConnectionRepository: modelConnectionRepository,
      ),
    );
  }
}

/// 只保留仍在应用配置内的插件池；切换为其他协议时不创建无关插件视图。
class ChatCompatibilitySurfacePool extends StatefulWidget {
  const ChatCompatibilitySurfacePool({
    super.key,
    required this.chat,
    required this.builder,
    this.runtimes = const [],
    this.characters,
    this.active = true,
    this.inlineLayout,
    this.inlineMessageFilter,
    this.display,
    this.nativeHost,
    this.readVariables,
    this.storageRepository,
    this.modelConnectionRepository,
    this.maxRetainedSessions = 1,
  });

  final ChatCardSessionHost chat;
  final Widget Function(BuildContext context, ChatInlineCardBinding binding)
  builder;
  final List<ChatCardSurfaceRuntime> runtimes;
  final CharacterRepository? characters;
  final bool active;
  final Object? inlineLayout;
  final bool Function(String messageKey)? inlineMessageFilter;
  final ChatDisplayText? display;
  final ChatNativePluginHost? nativeHost;
  final ChatCompatibilityVariables? Function(ChatSession, Set<String>)?
  readVariables;
  final CardStorageRepository? storageRepository;
  final ModelConnectionRepository? modelConnectionRepository;
  final int maxRetainedSessions;

  @override
  ChatCompatibilitySurfacePoolState createState() =>
      ChatCompatibilitySurfacePoolState();
}

class ChatCompatibilitySurfacePoolState
    extends State<ChatCompatibilitySurfacePool> {
  ChatCardSurfaceRuntime? _runtime;
  ChatCardSurfaceSessionHandle? _handle;
  Object _binding = Object();

  ChatCardSessionPort? get sessionPort {
    if (!widget.active) return null;
    if (!identical(
      resolveChatCardSurface(widget.runtimes, _currentProtocol(widget.chat)),
      _runtime,
    )) {
      return null;
    }
    final handle = _handle;
    return handle is ChatCardSessionPort ? handle : null;
  }

  void releaseAll() {
    final handle = _handle;
    _handle = null;
    _binding = Object();
    handle?.releaseAll();
  }

  void _bindHandle(Object binding, ChatCardSurfaceSessionHandle handle) {
    if (!mounted || !identical(binding, _binding)) {
      handle.releaseAll();
      return;
    }
    if (!identical(_handle, handle)) _handle?.releaseAll();
    _handle = handle;
  }

  @override
  void didUpdateWidget(ChatCompatibilitySurfacePool oldWidget) {
    super.didUpdateWidget(oldWidget);
    final runtime = _runtime;
    if (!identical(oldWidget.chat, widget.chat) ||
        (runtime != null &&
            !widget.runtimes.any((entry) => identical(entry, runtime)))) {
      releaseAll();
      _runtime = null;
    }
  }

  @override
  void dispose() {
    releaseAll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = resolveChatCardSurface(
      widget.runtimes,
      _currentProtocol(widget.chat),
    );
    // 离开某协议时保留已挂载的池，让其撤销当前会话并保留旧会话静态视图。
    // 首次遇到未知协议时不会为它兜底创建任何插件。
    final runtime = selected ?? _runtime;
    if (runtime == null) {
      return widget.builder(context, emptyChatInlineCardBinding);
    }
    if (!identical(runtime, _runtime)) {
      releaseAll();
      _runtime = runtime;
    }
    final binding = _binding;
    return KeyedSubtree(
      key: ObjectKey(binding),
      child: runtime.buildPool(
        ChatCardSurfacePoolRequest(
          chat: widget.chat,
          builder: widget.builder,
          onHandle: (handle) => _bindHandle(binding, handle),
          nativeHost: widget.nativeHost,
          characters: widget.characters,
          active: widget.active && selected != null,
          inlineLayout: widget.inlineLayout,
          inlineMessageFilter: widget.inlineMessageFilter,
          display: widget.display,
          readVariables: widget.readVariables,
          storageRepository: widget.storageRepository,
          modelConnectionRepository: widget.modelConnectionRepository,
          maxRetainedSessions: widget.maxRetainedSessions,
        ),
      ),
    );
  }
}
