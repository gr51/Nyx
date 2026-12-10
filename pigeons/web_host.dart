// 声明会话隔离的 WebHost 控制、事件、脚本回执及本地插件宿主的 Pigeon 标准通道契约。
import 'package:pigeon/pigeon.dart';

// 使用已锁定的 Pigeon 30.0.4，在允许生成后从仓库根目录执行（含行尾空白归一）：
// dart run tool/generate_web_host.dart
// 每个可信平台视图分配独立绑定名。将同一原始值传给 HostApi 的
// messageChannelSuffix 和事件流的 instanceName，由生成器添加分隔符。
// 双端产物与适配器同时接通前继续使用现有通道，不导入不存在的产物。
@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/core/platform/generated/web_host.g.dart',
    dartPackageName: 'nyx',
    kotlinOut:
        'android/app/src/main/kotlin/app/nyx/nyx/webview/WebHostApi.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'app.nyx.nyx.webview',
      errorClassName: 'WebHostPigeonError',
      useJni: false,
    ),
  ),
)
enum WebHostFailureCode {
  unavailable,
  busy,
  stale,
  invalidInput,
  inputTooLarge,
  forbidden,
  limit,
  timeout,
  closed,
  failed,
  rendererGone,
  notFound,
  conflict,
  saveFailed,
  denied,
}

enum WebHostCommandOutcome {
  accepted,
  deferred,
  superseded,
  rejected,
  cancelled,
  failed,
}

enum WebHostReplyOutcome { completed, cancelled, failed }

enum WebHostRevocationReason { cancelled, timeout, stale, unavailable, closed }

enum WebHostEventKind {
  state,
  diagnostics,
  cardAction,
  scriptRequest,
  scriptRequestRevoked,
  backgroundScriptState,
}

/// 可信调用者创建的挂载身份；与通道绑定名共同标识实例。
/// 命令执行与结果发布前逐字段校验，旧世代不得作用于同一视图的新挂载。
class WebHostScopeMessage {
  WebHostScopeMessage({
    required this.sessionId,
    required this.epoch,
    required this.generation,
  });

  String sessionId;
  int epoch;
  int generation;
}

/// 固定错误码，不携带原始异常、URL、消息正文或模型凭据。
class WebHostFailureMessage {
  WebHostFailureMessage({required this.code, this.recovery});

  WebHostFailureCode code;
  WebHostRecoveryAction? recovery;
}

enum WebHostRecoveryAction { none, retry, remount }

/// scope 原样回显；rejected/failed 必须携带固定 failure，其余结果不携带。
/// accepted 表示已执行或已接收，渲染就绪仍由同 scope 的状态事件确认。
/// superseded 表示命令被更新的同类操作替换，适配器按现有端口区分。
class WebHostCommandResult {
  WebHostCommandResult({
    required this.scope,
    required this.outcome,
    this.failure,
  });

  WebHostScopeMessage scope;
  WebHostCommandOutcome outcome;
  WebHostFailureMessage? failure;
}

/// 与 SandboxFrame 一一对应；最多 16 帧，文档与变量合计最多 1 MiB。
class WebHostFrameMessage {
  WebHostFrameMessage({
    required this.id,
    required this.document,
    required this.selection,
    required this.variablesJson,
    this.messageIndex,
  });

  String id;
  String document;
  int selection;
  String variablesJson;
  int? messageIndex;
}

/// 静态资源仅接受现有路径/MIME 白名单，不能把脚本混入静态资源表。
class WebHostAssetMessage {
  WebHostAssetMessage({required this.path, required this.bytes});

  String path;
  Uint8List bytes;
}

/// 宿主审核的离线脚本；固定摘要绑定字节，不授予脚本业务权限。
class WebHostScriptAssetMessage {
  WebHostScriptAssetMessage({
    required this.name,
    required this.mime,
    required this.version,
    required this.licenseId,
    required this.sha256,
    required this.bytes,
    required this.aliases,
  });

  String name;
  String mime;
  String version;
  String licenseId;
  String sha256;
  Uint8List bytes;
  List<String> aliases;
}

/// 源码和初始变量继续受现有单脚本/批次/深度/节点预算限制。
class WebHostBackgroundScriptMessage {
  WebHostBackgroundScriptMessage({
    required this.id,
    required this.content,
    required this.initialDataJson,
    this.module = false,
  });

  String id;
  String content;
  String initialDataJson;

  /// 作者脚本按 ES 模块执行；否则按经典脚本执行。由插件判断脚本类别。
  bool module;
}

/// 不接收 JS 指定的 origin 规则；虚拟源、帧委托及 profile 隔离由原生决定。
/// 外网开关必须由可信会话配置提供；默认可信不能绕过该开关或业务授权。
/// aliases 只映射已登记静态资源；scriptAssets 保留独立的审核与字节预算。
class WebHostStartRequest {
  WebHostStartRequest({
    required this.scope,
    required this.frames,
    required this.assets,
    required this.aliases,
    required this.scriptAssets,
    required this.externalResourcesEnabled,
    required this.enabledScriptMethods,
    required this.backgroundScripts,
    this.bridgeScript,
    this.backgroundScriptProtocol,
    this.backgroundScriptsRevision,
    this.forwardStaticClickHandlers,
    this.initialDataHandle,
  });

  WebHostScopeMessage scope;
  List<WebHostFrameMessage> frames;
  List<WebHostAssetMessage> assets;
  Map<String, String> aliases;
  List<WebHostScriptAssetMessage> scriptAssets;
  bool externalResourcesEnabled;
  List<String> enabledScriptMethods;
  List<WebHostBackgroundScriptMessage> backgroundScripts;
  String? bridgeScript;
  int? backgroundScriptProtocol;
  int? backgroundScriptsRevision;
  bool? forwardStaticClickHandlers;

  /// 同 scope 已提交的初始化数据句柄；null 安装空对象，句柄不包含文件路径。
  String? initialDataHandle;
}

/// 每个视图私有的初始化数据文件；分块大小只限制单次通道消息，不限制总文档。
/// 所有操作精确绑定 scope、handle；commit 完成严格 UTF-8/JSON 对象校验后才可 start。
@HostApi()
abstract class NyxSandboxInitialDataApi {
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  @asyncCallback
  WebHostCommandResult begin(
    WebHostScopeMessage scope,
    String handle,
    int totalBytes,
  );

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  @asyncCallback
  WebHostCommandResult append(
    WebHostScopeMessage scope,
    String handle,
    int offset,
    Uint8List bytes,
  );

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  @asyncCallback
  WebHostCommandResult commit(WebHostScopeMessage scope, String handle);

  /// 中止未认领传输；已由资源实例持有的文件由该实例关闭时释放。
  @asyncCallback
  WebHostCommandResult abort(WebHostScopeMessage scope, String handle);
}

class WebHostCapabilitiesMessage {
  WebHostCapabilitiesMessage({required this.backgroundScriptProtocol});

  /// 0 表示不支持，1 对应现有有界脚本清单协议。
  int backgroundScriptProtocol;
}

class WebHostProjectionRequest {
  WebHostProjectionRequest({
    required this.scope,
    required this.revision,
    required this.frames,
    this.bridgeScript,
  });

  WebHostScopeMessage scope;
  int revision;
  List<WebHostFrameMessage> frames;
  String? bridgeScript;
}

/// URL、来源和帧身份取自原生验证的文档记录，不接受作者自报。
/// 直连消息须核对 WebKit 回调的精确来源与主帧身份；经可信主帧委托的文档
/// 仍标记为子帧并独立校验文档租约及权限。URL 与来源不进入日志。
class WebHostDocumentIdentity {
  WebHostDocumentIdentity({
    required this.frameId,
    required this.documentUrl,
    required this.documentLeaseId,
    required this.revision,
    required this.origin,
    required this.isMainFrame,
  });

  String frameId;
  String documentUrl;
  String documentLeaseId;
  int revision;
  String origin;
  bool isMainFrame;
}

/// 请求身份必须包含文档租约与请求租约，不能只按 requestId 查找或回包。
class WebHostScriptRequestIdentity {
  WebHostScriptRequestIdentity({
    required this.document,
    required this.requestId,
    required this.requestLeaseId,
  });

  WebHostDocumentIdentity document;
  int requestId;
  String requestLeaseId;
}

class WebHostScriptDeliveryMessage {
  WebHostScriptDeliveryMessage({
    required this.document,
    required this.eventId,
    required this.event,
    required this.listenerId,
    required this.argsJson,
  });

  WebHostDocumentIdentity document;
  String eventId;
  String event;
  String listenerId;
  String argsJson;
}

/// Dart 请求撤销当前租约；匹配完整 scope、文档身份和请求身份后才撤销。
/// 撤销与完成共用单一终结点，旧身份或重复取消不影响其他请求。
class WebHostScriptCancellationRequest {
  WebHostScriptCancellationRequest({
    required this.scope,
    required this.request,
    required this.reason,
  });

  WebHostScopeMessage scope;
  WebHostScriptRequestIdentity request;
  WebHostRevocationReason reason;
}

/// completed 只带有界 resultJson（JSON null 写为字符串 "null"）；
/// failed 只带 failure，cancelled 两者皆空。原生以当前租约与截止时间裁决回执。
class WebHostScriptReplyMessage {
  WebHostScriptReplyMessage({
    required this.scope,
    required this.request,
    required this.outcome,
    this.resultJson,
    this.failure,
  });

  WebHostScopeMessage scope;
  WebHostScriptRequestIdentity request;
  WebHostReplyOutcome outcome;
  String? resultJson;
  WebHostFailureMessage? failure;
}

class WebHostFrameMeasurementResult {
  WebHostFrameMeasurementResult({
    required this.result,
    this.height,
    this.viewportHeight,
  });

  WebHostCommandResult result;
  double? height;
  double? viewportHeight;
}

/// scriptRequest 携带 request 和 remainingTimeoutMs（1..30000），
/// payloadJson 为含 method、params、messageIndex、selection 的有界对象。
/// scriptRequestRevoked 只携带同一 request 和 revocationReason，payloadJson 为 "{}"；
/// 其余事件不携带这些请求字段。请求所属文档从 request.document 读取，不重复传递。
/// payloadJson 不得覆盖类型化身份；按事件种类校验字段，并在解析前限制字节和深度。
class WebHostEventMessage {
  WebHostEventMessage({
    required this.scope,
    required this.kind,
    required this.payloadJson,
    this.document,
    this.request,
    this.remainingTimeoutMs,
    this.revocationReason,
  });

  WebHostScopeMessage scope;
  WebHostEventKind kind;
  String payloadJson;
  WebHostDocumentIdentity? document;
  WebHostScriptRequestIdentity? request;
  int? remainingTimeoutMs;
  WebHostRevocationReason? revocationReason;
}

/// 每个绑定只使用一个订阅。先订阅再启动；无接收者时拒绝新脚本请求。
/// 退订或替换订阅时撤销其在途租约；旧挂载的事件不得投递给新挂载。
/// scope 由可信宿主绑定；订阅本身不授予帧、跨 origin 或本地权限。
@EventChannelApi()
abstract class NyxWebHostEventChannelApi {
  WebHostEventMessage events();
}

/// 除视图绑定内的能力探测外，每个命令都传入 scope；Android 仍须检查当前视图、
/// origin、主帧、租约、版本、事件种类、负载预算和外网策略。
/// 大负载命令在后台预检和解码，随后回主线程重新检查 scope、版本与租约，
/// 再按当前状态提交。后台队列只保证处理器入口串行，不能保证异步提交顺序。
/// WebView、ProfileStore、事件 sink 和租约状态只在主线程访问；@asyncCallback
/// 仅改变回调签名，不能替代线程调度。后台预检失败使用固定错误结果。
@HostApi()
abstract class NyxWebHostControlApi {
  @asyncCallback
  WebHostCapabilitiesMessage getCapabilities();

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  @asyncCallback
  WebHostCommandResult start(WebHostStartRequest request);

  /// 使指定挂载失效，也阻止仍在后台准备的同世代 start 在停用后提交。
  @asyncCallback
  WebHostCommandResult stop(WebHostScopeMessage scope);

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  @asyncCallback
  WebHostCommandResult syncProjection(WebHostProjectionRequest request);

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  @asyncCallback
  WebHostCommandResult syncScriptState(
    WebHostScopeMessage scope,
    String stateJson,
    String bridgeScript,
  );

  @asyncCallback
  WebHostCommandResult setBackgroundScriptsActive(
    WebHostScopeMessage scope,
    bool active,
  );

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  @asyncCallback
  WebHostCommandResult dispatchScriptEvent(
    WebHostScopeMessage scope,
    WebHostScriptDeliveryMessage event,
  );

  @asyncCallback
  WebHostCommandResult rebuildFrame(WebHostScopeMessage scope, String frameId);

  @asyncCallback
  WebHostCommandResult destroyFrame(WebHostScopeMessage scope, String frameId);

  @asyncCallback
  WebHostCommandResult setViewportHeight(
    WebHostScopeMessage scope,
    double height,
  );

  /// Flutter 计算的平台视图本地可见矩形，逻辑像素；只供布局，不授予任何脚本能力。
  @asyncCallback
  WebHostCommandResult setVisibleBounds(
    WebHostScopeMessage scope,
    double top,
    double height,
    double width,
  );

  @asyncCallback
  WebHostFrameMeasurementResult measureFrame(
    WebHostScopeMessage scope,
    String frameId,
  );

  /// requestLeaseId/documentLeaseId 用于精确关联；完成/取消/超时仅能终结一次。
  /// Dart 处理器逐 scope 与租约校验后才回包；scope 相同仍不代表已授权。
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  @asyncCallback
  WebHostCommandResult completeScriptRequest(WebHostScriptReplyMessage reply);

  @asyncCallback
  WebHostCommandResult cancelScriptRequest(
    WebHostScriptCancellationRequest request,
  );
}

/// 本地插件启动快照；字段与插件业务协议一致，原生按既有路径、能力与字节预算逐项校验。
/// sessionEpoch/run 与插件消息里的同名 scope 字段一一对应。
class WebHostPluginStartMessage {
  WebHostPluginStartMessage({
    required this.sessionId,
    required this.instanceId,
    required this.sessionEpoch,
    required this.run,
    required this.entry,
    required this.css,
    required this.files,
    required this.capabilities,
    required this.contextJson,
    required this.initialState,
  });

  String sessionId;
  String instanceId;
  int sessionEpoch;
  int run;
  String entry;
  List<String> css;
  Map<String, Uint8List> files;
  List<String> capabilities;
  String contextJson;
  Map<String, String> initialState;
}

/// 引擎级执行管理器拥有插件实例；runtimeId 独立于可选的平台视图编号。
/// create 后使用 runtimeId 作为 NyxPluginHostApi/CallbackApi 的通道后缀。
/// dispose 关闭通道并释放执行文档，surface 的挂载或移除不调用它。
@HostApi()
abstract class NyxPluginRuntimeManagerApi {
  void create(String runtimeId);
  void dispose(String runtimeId);
}

/// 本地插件执行实例上的控制命令；与可见 surface 的生命周期无关。
/// event、generationDelta、stop 的参数为含完整插件 scope 的有界 JSON 对象。
/// 原生拒绝时以固定错误码失败，不回传原始异常。
@HostApi()
abstract class NyxPluginHostApi {
  void start(WebHostPluginStartMessage request);
  void event(String messageJson);
  void generationDelta(String messageJson);
  void stop(String scopeJson);
}

/// 原生向 Dart 转交插件文档的状态、存储、通用 SDK 与生成请求；Dart 逐项核对 scope 与能力。
/// sdk 返回任意值的 JSON 编码（null 写为字符串 "null"），不附加业务信封；
/// 原生校验结果的长度、UTF-8、深度及节点预算，再绑定原文档租约回执。
/// storage 的 get 返回值、generation 的文本均受原有长度上限约束。
@FlutterApi()
abstract class NyxPluginHostCallbackApi {
  @asyncCallback
  void state(String messageJson);

  @asyncCallback
  String? storage(String messageJson);

  @asyncCallback
  String sdk(String messageJson);

  @asyncCallback
  String generation(String messageJson);
}
