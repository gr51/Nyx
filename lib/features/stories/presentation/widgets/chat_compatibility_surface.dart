// 定义卡片内置视图的核心侧插槽：只按运行协议向卡片运行时插件索取视图，不认识任何酒馆 API。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/plugins/domain/services/builtin_native_plugin_catalog.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart'
    show NyxPromptInjection;
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/repositories/card_storage_repository.dart';
import 'package:nyx/features/stories/domain/models/variable_address.dart';
import 'package:nyx/features/stories/domain/models/variable_snapshot.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_variable_view.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_session_host.dart';

/// 只把会话唯一的 WebView 挂到其所属楼层。
class ChatInlineCompatibilityScope extends InheritedWidget {
  const ChatInlineCompatibilityScope({
    super.key,
    required this.messageKey,
    required this.card,
    required super.child,
  });

  final String? messageKey;
  final Widget? card;

  static ChatInlineCompatibilityScope? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ChatInlineCompatibilityScope>();

  Widget? cardFor(String key) => messageKey == key ? card : null;

  @override
  bool updateShouldNotify(ChatInlineCompatibilityScope oldWidget) =>
      messageKey != oldWidget.messageKey || !identical(card, oldWidget.card);
}

/// 多会话保活表面池传给子页面的实时卡片绑定。
typedef ChatInlineCardBinding = ({
  String? sessionId,
  String? messageKey,
  Widget? card,
});

const ChatInlineCardBinding emptyChatInlineCardBinding = (
  sessionId: null,
  messageKey: null,
  card: null,
);

/// 单张卡片的运行请求；字段与会话视图模型一致，由插件自行解释。
final class ChatCardSurfaceRequest {
  const ChatCardSurfaceRequest({
    required this.chat,
    required this.fallback,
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
  });

  final ChatCardSessionHost chat;
  final Widget fallback;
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
}

/// 跨会话保活的接口池请求：插件保留最近若干会话的视图，并把释放句柄交回核心。
final class ChatCardSurfacePoolRequest {
  const ChatCardSurfacePoolRequest({
    required this.chat,
    required this.builder,
    required this.onHandle,
    this.characters,
    this.active = true,
    this.inlineLayout,
    this.inlineMessageFilter,
    this.display,
    this.readVariables,
    this.storageRepository,
    this.maxRetainedSessions = 3,
  });

  final ChatCardSessionHost chat;
  final Widget Function(BuildContext context, ChatInlineCardBinding binding)
  builder;
  final void Function(ChatCardSurfaceSessionHandle handle) onHandle;
  final CharacterRepository? characters;
  final bool active;
  final Object? inlineLayout;
  final bool Function(String messageKey)? inlineMessageFilter;
  final ChatDisplayText? display;
  final ChatCompatibilityVariables? Function(ChatSession, Set<String>)?
  readVariables;
  final CardStorageRepository? storageRepository;
  final int maxRetainedSessions;
}

/// 页面关闭前撤销全部租约；由插件池实现，核心只持有句柄。
abstract interface class ChatCardSurfaceSessionHandle {
  void releaseAll();
}

/// 卡片脚本向核心聊天页暴露的会话级端口。
/// 由卡片运行时插件实现并自行解释协议；核心只按当前会话投影，不认识的实现直接忽略。
abstract interface class ChatCardSessionPort
    implements ChatCardSurfaceSessionHandle {
  /// 本轮请求可消费的提示注入；插件撤销、禁用或会话切换后必须返回空。
  List<NyxPromptInjection> promptInjections();

  /// 生成成功后移除一次性注入。
  void consumePromptInjections(List<NyxPromptInjection> used);

  /// 当前会话可见的脚本按钮；没有按钮时返回空列表。
  List<({String id, String label})> scriptButtons();

  /// 派发一个已保存按钮的点击事件；未知或过期按钮静默忽略。
  void triggerScriptButton(String id);
}

/// 卡片内置视图扩展点：卡片运行时插件按协议注册，核心按协议索取视图。
abstract interface class ChatCardSurfaceRuntime {
  String get pluginId;
  Set<String> get protocols;
  Widget buildSurface(ChatCardSurfaceRequest request);
  Widget buildPool(ChatCardSurfacePoolRequest request);
}

/// 内置目录是插件注册的唯一组合点，核心只按协议取已登记的视图实现。
BuiltinNativePluginCatalog? _catalogCache;
BuiltinNativePluginCatalog get _catalog =>
    _catalogCache ??= BuiltinNativePluginCatalog();

/// 协议命中时用该插件；未命中时仍交给已登记的卡片视图，由插件按会话自行判断是否接管。
ChatCardSurfaceRuntime? _runtimeFor(String? protocol) {
  Object? surface = protocol == null ? null : _catalog.cardSurfaceFor(protocol)?.cardSurface;
  if (surface == null) {
    for (final entry in _catalog.entries) {
      if (entry.cardSurface != null) {
        surface = entry.cardSurface;
        break;
      }
    }
  }
  return surface is ChatCardSurfaceRuntime ? surface : null;
}

String? _currentProtocol(ChatCardSessionHost chat) =>
    chat.currentSession?.character.runtimeProtocol.name;

/// 单张卡片的 WebView 内置视图；插件未接管时保持原生正文。
class ChatCompatibilitySurface extends StatelessWidget {
  const ChatCompatibilitySurface({
    super.key,
    required this.chat,
    required this.fallback,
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
  });

  final ChatCardSessionHost chat;
  final Widget fallback;
  final CharacterRepository? characters;
  final bool active;

  /// 非空时该表面只绑定指定会话：切去其他会话后在后台保留 WebView 与 DOM，切回时重绑脚本宿主。
  final String? targetSessionId;

  /// 由外层多会话池传入：表示当前帧外层是否正在将本会话卡片挂入对话流，避免同一 GlobalKey 同帧双挂载。
  final bool inlineMounted;

  /// 配合 [targetSessionId] 使用：通知外层多会话池当前楼层 key 与卡片视图引用。
  final void Function(String? messageKey, Widget? card)? onInlineCardChanged;
  final ChatDisplayText? display;
  final ChatCompatibilityVariables? Function(ChatSession, Set<String>)?
  readVariables;
  final VariableSnapshot? variables;
  final CardStorageRepository? storageRepository;

  /// key 为 ChatDisplayText 的稳定消息 key；地址须与真实当前 swipe 对应。
  final Map<String, VariableAddress> messageVariables;

  @override
  Widget build(BuildContext context) {
    final runtime = _runtimeFor(_currentProtocol(chat));
    if (runtime == null) return fallback;
    return runtime.buildSurface(
      ChatCardSurfaceRequest(
        chat: chat,
        fallback: fallback,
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
      ),
    );
  }
}

/// 在会话切换时保留最近若干活跃会话的卡片视图；插件未接管时直接透传原生对话。
class ChatCompatibilitySurfacePool extends StatefulWidget {
  const ChatCompatibilitySurfacePool({
    super.key,
    required this.chat,
    required this.builder,
    this.characters,
    this.active = true,
    this.inlineLayout,
    this.inlineMessageFilter,
    this.display,
    this.readVariables,
    this.storageRepository,
    this.maxRetainedSessions = 3,
  });

  final ChatCardSessionHost chat;
  final Widget Function(BuildContext context, ChatInlineCardBinding binding)
  builder;
  final CharacterRepository? characters;
  final bool active;
  final Object? inlineLayout;
  final bool Function(String messageKey)? inlineMessageFilter;
  final ChatDisplayText? display;
  final ChatCompatibilityVariables? Function(ChatSession, Set<String>)?
  readVariables;
  final CardStorageRepository? storageRepository;
  final int maxRetainedSessions;

  @override
  ChatCompatibilitySurfacePoolState createState() =>
      ChatCompatibilitySurfacePoolState();
}

class ChatCompatibilitySurfacePoolState
    extends State<ChatCompatibilitySurfacePool> {
  ChatCardSurfaceSessionHandle? _handle;

  /// 插件池同时提供会话级按钮与注入入口；未提供时聊天页保持原生输入区。
  ChatCardSessionPort? get sessionPort {
    final handle = _handle;
    return handle is ChatCardSessionPort ? handle : null;
  }

  /// 页面关闭时先撤销全部 lease，再关闭模型和 SQLite。
  void releaseAll() => _handle?.releaseAll();

  void _bindHandle(ChatCardSurfaceSessionHandle handle) => _handle = handle;

  @override
  Widget build(BuildContext context) {
    final runtime = _runtimeFor(_currentProtocol(widget.chat));
    if (runtime == null) {
      return widget.builder(context, emptyChatInlineCardBinding);
    }
    return runtime.buildPool(
      ChatCardSurfacePoolRequest(
        chat: widget.chat,
        builder: widget.builder,
        onHandle: _bindHandle,
        characters: widget.characters,
        active: widget.active,
        inlineLayout: widget.inlineLayout,
        inlineMessageFilter: widget.inlineMessageFilter,
        display: widget.display,
        readVariables: widget.readVariables,
        storageRepository: widget.storageRepository,
        maxRetainedSessions: widget.maxRetainedSessions,
      ),
    );
  }
}
