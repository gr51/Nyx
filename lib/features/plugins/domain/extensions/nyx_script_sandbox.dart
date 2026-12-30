// 定义脚本沙箱运行时的注册接口和宿主绑定的消息上下文。
import 'dart:async';

/// 为指定协议提供沙箱挂载和消息处理的插件扩展。
abstract interface class NyxScriptSandboxRuntime {
  String get id;
  Set<String> get protocols;

  FutureOr<void> attach(NyxScriptSandboxRequest request);

  FutureOr<Object?> handleMessage(
    NyxScriptSandboxRequest request,
    Map<String, Object?> message,
  );
}

/// 将静态文档的真实点击属性解析为待用户确认的回复。
abstract interface class NyxScriptSandboxStaticClicks {
  bool get handlesStaticClicks;
  FutureOr<String?> resolveStaticClick(
    NyxScriptSandboxRequest request,
    String source,
  );
}

/// 在插件自身运行环境中生成静态文档，展示宿主仍关闭文档脚本。
abstract interface class NyxScriptSandboxStaticDocuments {
  bool get handlesStaticDocuments;

  /// 返回 null 时保留原文档。快照读取经 request 的逐调用租约执行。
  FutureOr<String?> renderStaticDocument(
    NyxScriptSandboxRequest request,
    NyxScriptSandboxStaticDocument document,
  );
}

/// 宿主选中的原始文档及消息地址，插件不能自行改写帧身份。
final class NyxScriptSandboxStaticDocument {
  const NyxScriptSandboxStaticDocument({
    required this.frameId,
    required this.messageId,
    required this.html,
    required this.selection,
    this.messageIndex,
  });

  final String frameId;
  final String messageId;
  final String html;
  final int selection;
  final int? messageIndex;
}

/// 显式请求脚本执行的文档；普通 HTML 内容不自动升级为此类型。
final class NyxScriptSandboxDocument {
  NyxScriptSandboxDocument({
    required this.protocol,
    this.html = '',
    this.useConversationDocuments = false,
    this.staticFallback = false,
    this.bridgeScript = '',
    this.initialDataJson = '{}',
    this.externalResourcesEnabled = true,
    Iterable<NyxScriptSandboxBackgroundScript> backgroundScripts = const [],
  }) : backgroundScripts = List.unmodifiable(backgroundScripts);

  final String protocol;
  final String html;
  final bool useConversationDocuments;
  final bool staticFallback;
  final String bridgeScript;

  /// 原始 JSON 对象；宿主在 bridge 与作者脚本前安装为 NyxSandbox.initialData。
  /// 仅用于文档初始化，后续状态变化由插件 API 处理。
  final String initialDataJson;
  final bool externalResourcesEnabled;
  final List<NyxScriptSandboxBackgroundScript> backgroundScripts;
}

/// 后台脚本保持独立文档，不拼入各个前台消息帧。
final class NyxScriptSandboxBackgroundScript {
  NyxScriptSandboxBackgroundScript({
    required this.id,
    required this.source,
    Map<String, Object?> initialData = const {},
    this.module = false,
  }) : initialData = Map.unmodifiable(initialData);

  final String id;
  final String source;
  final Map<String, Object?> initialData;
  final bool module;
}

/// 身份字段由宿主绑定，撤销信号同时约束插件的快照读取与文档处理。
final class NyxScriptSandboxRequest {
  const NyxScriptSandboxRequest({
    required this.sessionId,
    required this.cardId,
    required this.protocol,
    required this.sandboxId,
    this.isCurrent,
    this.revoked,
  });

  final String sessionId;
  final String cardId;
  final String protocol;
  final String sandboxId;
  final bool Function()? isCurrent;

  /// 宿主取消当前调用时完成。异步实现可用它协作取消。
  final Future<void>? revoked;
}
