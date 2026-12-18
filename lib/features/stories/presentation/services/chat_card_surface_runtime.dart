// 定义卡片展示插件与聊天页面之间的视图、会话端口及保活池契约。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart'
    show NyxPromptInjection;

import '../../domain/models/chat_session.dart';
import '../../domain/models/variable_address.dart';
import '../../domain/models/variable_snapshot.dart';
import '../../domain/repositories/card_storage_repository.dart';
import '../view_models/chat_display_text.dart';
import '../view_models/chat_variable_view.dart';
import 'chat_card_session_host.dart';

import 'package:nyx/features/stories/presentation/plugin_host/chat_native_plugin_host.dart';

/// 多会话保活表面池传给子页面的实时卡片绑定。
typedef ChatInlineCardSegment = ({
  String messageKey,
  int start,
  int end,
  int frameIndex,
});

typedef ChatInlineCardSlot = ({ChatInlineCardSegment segment, Widget card});

typedef ChatInlineCardBinding = ({
  String? sessionId,
  String? messageKey,
  Widget? card,
  ChatInlineCardSegment? segment,
  List<ChatInlineCardSlot> segments,
  bool loading,
  bool isHistoricalMessage,
  bool Function(String messageKey)? canLoadMessage,
  void Function(String messageKey)? onLoadMessage,
  VoidCallback? onReturnToLatest,
});

const ChatInlineCardBinding emptyChatInlineCardBinding = (
  sessionId: null,
  messageKey: null,
  card: null,
  segment: null,
  segments: [],
  loading: false,
  isHistoricalMessage: false,
  canLoadMessage: null,
  onLoadMessage: null,
  onReturnToLatest: null,
);

/// 单张卡片的运行请求；具体协议由接管它的插件解释。
final class ChatCardSurfaceRequest {
  const ChatCardSurfaceRequest({
    required this.chat,
    required this.fallback,
    this.nativeHost,
    this.characters,
    this.active = true,
    this.targetSessionId,
    this.inlineMounted = false,
    this.onInlineCardChanged,
    this.display,
    this.readVariables,
    this.variables,
    this.messageVariables = const {},
    this.storageRepository,
    this.modelConnectionRepository,
  });

  final ChatCardSessionHost chat;
  final Widget fallback;
  final ChatNativePluginHost? nativeHost;
  final CharacterRepository? characters;
  final bool active;
  final String? targetSessionId;
  final bool inlineMounted;
  final void Function(String? messageKey, Widget? card)? onInlineCardChanged;
  final ChatDisplayText? display;
  final ChatCompatibilityVariables? Function(ChatSession, Set<String>)?
  readVariables;
  final VariableSnapshot? variables;
  final Map<String, VariableAddress> messageVariables;
  final CardStorageRepository? storageRepository;
  final ModelConnectionRepository? modelConnectionRepository;
}

/// 插件保留最近若干会话的视图，并向宿主提供统一释放句柄。
final class ChatCardSurfacePoolRequest {
  const ChatCardSurfacePoolRequest({
    required this.chat,
    required this.builder,
    required this.onHandle,
    this.nativeHost,
    this.characters,
    this.active = true,
    this.inlineLayout,
    this.inlineMessageFilter,
    this.display,
    this.readVariables,
    this.storageRepository,
    this.modelConnectionRepository,
    this.maxRetainedSessions = 1,
  });

  final ChatCardSessionHost chat;
  final Widget Function(BuildContext context, ChatInlineCardBinding binding)
  builder;
  final void Function(ChatCardSurfaceSessionHandle handle) onHandle;
  final ChatNativePluginHost? nativeHost;
  final CharacterRepository? characters;
  final bool active;
  final Object? inlineLayout;
  final bool Function(String messageKey)? inlineMessageFilter;
  final ChatDisplayText? display;
  final ChatCompatibilityVariables? Function(ChatSession, Set<String>)?
  readVariables;
  final CardStorageRepository? storageRepository;
  final ModelConnectionRepository? modelConnectionRepository;
  final int maxRetainedSessions;
}

abstract interface class ChatCardSurfaceSessionHandle {
  void releaseAll();
}

/// 卡片脚本向当前会话暴露按钮与提示注入；租约撤销后应返回空投影。
abstract interface class ChatCardSessionPort
    implements ChatCardSurfaceSessionHandle {
  List<NyxPromptInjection> promptInjections();
  void consumePromptInjections(List<NyxPromptInjection> used);
  List<({String id, String label})> scriptButtons();
  void triggerScriptButton(String id);
}

/// 聊天界面用于挂载卡片与保活池的展示契约。
abstract interface class ChatCardSurfaceRuntime {
  String get pluginId;
  Set<String> get protocols;
  Widget buildSurface(ChatCardSurfaceRequest request);
  Widget buildPool(ChatCardSurfacePoolRequest request);
}

/// 原生插件在卡运行时注册中提供 Flutter 卡片与会话池。
abstract interface class ChatNativeCardRuntime implements NyxCardRuntime {
  ChatCardSurfaceRuntime get cardSurface;
}

NyxCardRuntimeRequest chatCardRuntimeRequest(ChatSession session) {
  const prefix = 'requires:';
  final character = session.character;
  final requires = character.tags
      .where((tag) => tag.startsWith(prefix))
      .map((tag) => tag.substring(prefix.length).trim())
      .where((id) => id.isNotEmpty)
      .firstOrNull;
  return NyxCardRuntimeRequest(
    cardId: character.id,
    protocol: character.runtimeProtocolId,
    requires: requires,
  );
}

/// 当当前会话由卡片表面或脚本运行时接管时，视觉小说外观不可用的原因提示。
const chatCardSurfaceGalgameDisabledReason = '当前角色卡使用自定义界面或脚本渲染，暂不支持视觉小说模式';

/// 当前会话是否存在已激活的自定义卡片表面/脚本运行时接管。
/// 仅当角色卡明确携带内嵌脚本、或绑定了非默认（非 nyxNative）的自定义界面运行时时才禁用视觉小说模式。
bool hasActiveCardSurfaceRuntime(
  ChatSession? session,
  ChatNativePluginHost? host,
) {
  if (session == null || host == null || !host.isCurrent) return false;
  final character = session.character;
  final hasCustomSurface =
      character.hasEmbeddedScripts ||
      character.declaredRuntimeProtocol != null ||
      character.tags.any((tag) => tag.startsWith('requires:'));
  if (!hasCustomSurface) return false;
  final runtime = host.registry
      .cardRuntimeFor(chatCardRuntimeRequest(session))
      ?.runtime;
  return runtime is NyxCardRuntimeSurface || runtime is ChatNativeCardRuntime;
}

/// 仅按声明的协议匹配，未知协议不转交给无关插件。
ChatCardSurfaceRuntime? resolveChatCardSurface(
  Iterable<ChatCardSurfaceRuntime> runtimes,
  String? protocol,
) {
  if (protocol == null) return null;
  for (final runtime in runtimes) {
    if (runtime.protocols.contains(protocol)) return runtime;
  }
  return null;
}
