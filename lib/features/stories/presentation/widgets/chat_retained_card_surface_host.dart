// 承载聊天页保留的离线卡片表面池、运行时解析、资产预热与插件启动等待门。
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

import '../../domain/repositories/card_storage_repository.dart';
import '../plugin_host/chat_native_plugin_host.dart';
import '../services/chat_card_session_adapter.dart';
import '../services/chat_sandbox_document_source.dart';
import '../services/chat_sdk_card_surface_runtime.dart';
import '../view_models/chat_card_assets.dart';
import '../view_models/chat_display_text.dart';
import '../view_models/chat_plugin_execution_controller.dart';
import '../view_models/chat_view_model.dart';
import 'chat_compatibility_surface.dart';
import 'chat_dialogue_message.dart';

class ChatRetainedCardSurfaceHost extends StatefulWidget {
  const ChatRetainedCardSurfaceHost({
    super.key,
    required this.cardSurfacesKey,
    required this.conversationKey,
    required this.model,
    required this.cardSessionHost,
    required this.nativePluginHost,
    required this.sdkCardSurfaceRuntime,
    required this.pluginExecutionController,
    required this.characterRepository,
    required this.cardStorageRepository,
    required this.connectionRepository,
    required this.display,
    required this.active,
    required this.messages,
    required this.buildConversation,
  });

  final GlobalKey<ChatCompatibilitySurfacePoolState> cardSurfacesKey;
  final GlobalKey conversationKey;
  final ChatViewModel? model;
  final ChatCardSessionAdapter? cardSessionHost;
  final ChatNativePluginHost? nativePluginHost;
  final ChatSdkCardSurfaceRuntime sdkCardSurfaceRuntime;
  final ChatPluginExecutionController? pluginExecutionController;
  final CharacterRepository? characterRepository;
  final CardStorageRepository? cardStorageRepository;
  final ModelConnectionRepository? connectionRepository;
  final ChatDisplayText? display;
  final bool active;
  final List<Widget> messages;
  final Widget Function(ChatInlineCardBinding binding) buildConversation;

  @override
  State<ChatRetainedCardSurfaceHost> createState() =>
      _ChatRetainedCardSurfaceHostState();
}

class _ChatRetainedCardSurfaceHostState
    extends State<ChatRetainedCardSurfaceHost> {
  String? _lastSurfaceDebugPayload;
  Timer? _pluginGateTimer;
  String? _pluginGateSessionId;
  bool _pluginGateTimedOut = false;

  @override
  void dispose() {
    _pluginGateTimer?.cancel();
    _pluginGateTimer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    if (model == null) {
      return widget.buildConversation(emptyChatInlineCardBinding);
    }
    final layout = context.nyx.layoutMode;
    final latest = widget.messages.whereType<ChatDialogueMessage>().lastOrNull;
    final session = model.currentSession;
    final host = widget.nativePluginHost;
    final runtimes = <ChatCardSurfaceRuntime>[];
    if (session != null && host?.isCurrent == true) {
      final request = chatCardRuntimeRequest(session);
      final registry = host!.registry;
      final resolution = registry.cardRuntimeFor(request);
      final selected = resolution?.runtime;
      if (kDebugMode) {
        final payload =
            '{"session":"${session.id}","protocol":"${session.character.runtimeProtocolId}",'
            '"resolution":"${resolution?.runtime.runtimeType}","selected":"${selected.runtimeType}",'
            '"runtimes":${registry.cardRuntimes.length},"current":${host.isCurrent}}';
        if (payload != _lastSurfaceDebugPayload) {
          _lastSurfaceDebugPayload = payload;
          unawaited(() async {
            try {
              final dir = await getApplicationDocumentsDirectory();
              await File('${dir.path}/nyx-surface-debug.json')
                  .writeAsString(payload, flush: true);
            } on Object {
              // 调试日志写入失败不影响渲染。
            }
          }());
        }
      }
      if (selected is NyxCardRuntimeSurface) {
        runtimes.add(widget.sdkCardSurfaceRuntime);
      }
    }
    final sessionId = session?.id;
    if (_pluginGateSessionId != sessionId) {
      _pluginGateTimer?.cancel();
      _pluginGateTimer = null;
      _pluginGateSessionId = sessionId;
      _pluginGateTimedOut = false;
      if (session != null) {
        warmChatCardAssets(widget.characterRepository, session.character);
      }
    }
    final expectsCardRuntime =
        runtimes.isEmpty &&
        !_pluginGateTimedOut &&
        session != null &&
        session.pluginGrants.any((grant) => !grant.isNativeCardGrant) &&
        projectChatSandboxDocuments(
              session,
              display: widget.display,
              streamOverride: model.deferredPresentationStream(session.id),
            ).messageKey !=
            null;
    final controller = widget.pluginExecutionController;

    Widget buildPool({required bool pluginLoading}) {
      return ChatCompatibilitySurfacePool(
        key: widget.cardSurfacesKey,
        runtimes: runtimes,
        chat: widget.cardSessionHost!,
        characters: widget.characterRepository,
        nativeHost: widget.nativePluginHost,
        display: widget.display,
        active: widget.active,
        inlineLayout: (layout, widget.nativePluginHost != null),
        inlineMessageFilter: layout == NyxLayoutMode.galgame && latest != null
            ? (messageKey) => latest.compatibilityMessageKey == messageKey
            : null,
        storageRepository: widget.cardStorageRepository,
        modelConnectionRepository: widget.connectionRepository,
        readVariables: (session, keys) =>
            model.readCompatibilityVariables(session, keys),
        builder: (_, binding) => KeyedSubtree(
          key: widget.conversationKey,
          child: widget.buildConversation((
            sessionId: binding.sessionId,
            messageKey: binding.messageKey,
            card: binding.card,
            segment: binding.segment,
            segments: binding.segments,
            loading: pluginLoading || binding.loading,
            isHistoricalMessage: binding.isHistoricalMessage,
            canLoadMessage: binding.canLoadMessage,
            onLoadMessage: binding.onLoadMessage,
            onReturnToLatest: binding.onReturnToLatest,
          )),
        ),
      );
    }

    if (!expectsCardRuntime) {
      _pluginGateTimer?.cancel();
      _pluginGateTimer = null;
      return buildPool(pluginLoading: false);
    }

    Widget buildGated(BuildContext context) {
      final awaiting =
          !_pluginGateTimedOut &&
          (controller == null || controller.awaitingStartup);
      if (awaiting) {
        _pluginGateTimer ??= Timer(const Duration(seconds: 4), () {
          _pluginGateTimer = null;
          if (mounted && !_pluginGateTimedOut) {
            setState(() => _pluginGateTimedOut = true);
          }
        });
      } else if (_pluginGateTimer != null) {
        _pluginGateTimer?.cancel();
        _pluginGateTimer = null;
      }
      return buildPool(pluginLoading: awaiting);
    }

    if (controller == null) return buildGated(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => buildGated(context),
    );
  }
}
