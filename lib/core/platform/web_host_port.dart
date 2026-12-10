// 定义卡片与插件 Web 宿主的纯 Dart 控制命令及可选共享能力契约。
import 'script_sandbox/background_scripts.dart';
import 'script_sandbox/sandbox_assets.dart';
import 'script_sandbox/sandbox_projection.dart';
import 'web_host_lifecycle.dart';

export 'web_host_lifecycle.dart';

typedef WebHostScriptDelivery = ({
  int revision,
  String frameId,
  String documentUrl,
  String documentLeaseId,
  String eventId,
  String event,
  String listenerId,
  List<Object?> args,
});

typedef WebHostFrameMeasurement = ({double height, double viewportHeight});

enum WebHostBackgroundActivation { applied, deferred, superseded, rejected }

enum WebHostEventKind {
  state,
  diagnostics,
  cardAction,
  scriptRequest,
  scriptRequestRevoked,
  backgroundScriptState,
}

/// 类型化的挂载身份不代表已授权；控制器仍校验来源、版本、负载及租约。
final class WebHostEvent {
  const WebHostEvent({
    required this.scope,
    required this.kind,
    required this.payload,
  });

  final WebHostScope scope;
  final WebHostEventKind kind;
  final Map<Object?, Object?> payload;
}

/// 脚本请求复用事件入口，通过返回值或 [WebHostException] 回执。
typedef WebHostEventHandler = Future<Object?> Function(WebHostEvent event);

/// 既有码值构造保持可用；恢复信息不携带原生异常或敏感上下文。
final class WebHostException implements Exception {
  const WebHostException(this.code, {this.recovery = WebHostRecovery.none});

  WebHostException.fromFailure(WebHostFailure failure)
    : code = failure.code,
      recovery = failure.recovery;

  final String code;
  final WebHostRecovery recovery;

  WebHostFailure get failure => WebHostFailure(code, recovery: recovery);

  @override
  String toString() => 'WebHostException(${failure.kind.name})';
}

/// 已创建的兼容卡片宿主。平台视图的挂载和布局由调用方管理。
abstract interface class WebHostPort {
  /// 绑定唯一的会话控制器；传入 null 时立即停止转发新事件。
  void setEventHandler(WebHostEventHandler? handler);

  Future<bool> supportsBackgroundScripts();

  /// 返回是否接受启动；渲染就绪由同一 [scope] 的状态事件通知。
  /// [enabledScriptMethods] 由可信调用方提供，只限制传输，不代替业务授权。
  /// [initialDataJson] 是一次性 JSON 对象，通过独立资源在作者脚本之前安装。
  Future<bool> start(
    WebHostScope scope, {
    required SandboxProjection projection,
    required SandboxAssets assets,
    required bool externalResourcesEnabled,
    String? bridgeScript,
    String initialDataJson = '{}',
    Set<String>? enabledScriptMethods,
    SandboxBackgroundScriptSet? backgroundScriptSet,
    List<String> backgroundScripts = const [],
  });

  Future<void> stop(WebHostScope scope);

  Future<bool> syncProjection(
    WebHostScope scope, {
    required int revision,
    required SandboxProjection projection,
    String? bridgeScript,
  });

  Future<bool> syncScriptState(
    WebHostScope scope, {
    required Map<String, Object?> state,
    required String bridgeScript,
  });

  Future<WebHostBackgroundActivation> setBackgroundScriptsActive(
    WebHostScope scope,
    bool active,
  );

  Future<bool> dispatchScriptEvent(
    WebHostScope scope,
    WebHostScriptDelivery event,
  );

  Future<bool> changeFrame(
    WebHostScope scope,
    String id, {
    required bool rebuild,
  });

  Future<bool> setViewportHeight(WebHostScope scope, double height);

  Future<WebHostFrameMeasurement?> measureFrame(WebHostScope scope, String id);
}

/// 卡片和插件可独立实现的生命周期能力，不要求插件实现兼容卡投影命令。
/// 消费者通过类型检查发现能力；未实现时保留既有启停通道。
/// 使用各自原有挂载入口创建实例后，先绑定观察者再启动文档；
/// 所有命令、回调与异步完成均按完整 WebHostInstance 核对，不按会话批量清理。
/// 共享能力不增加第二套 start，也不要求调用方伪造卡片投影来启动插件。
abstract interface class WebHostLifecyclePort {
  /// 每个实例只绑定一个观察者；null 立即停止该实例后续通知。
  /// 回调替换和释放不得解除同会话其他实例或新 generation 的绑定。
  /// 绑定后发布该实例当前状态；迟到的旧身份绑定不得覆盖活动实例观察者。
  void setLifecycleHandler(
    WebHostInstance instance,
    WebHostLifecycleHandler? handler,
  );

  /// 暂停当前实例的作者脚本与事件投递；返回 true 后不得再启动新业务请求。
  /// 已交给业务的请求须撤销租约，处理方仍负责在最终提交点检查租约。
  Future<bool> suspend(WebHostInstance instance);

  /// 恢复同一活动实例；不得恢复过期文档租约或被撤销的业务权限。
  /// 进程丢失或实例已释放时返回 false，由调用方以新 generation 重新挂载。
  Future<bool> resume(WebHostInstance instance);

  /// 幂等释放指定实例、租约与处理器；完成后该身份不再接收命令或事件。
  /// 旧身份的迟到释放只能清理旧资源，不得销毁更新世代的宿主。
  Future<void> disposeInstance(WebHostInstance instance);
}

/// 共享完整视口能力；不改变 WebHostPort.setViewportHeight 的现有签名。
abstract interface class WebHostViewportPort {
  /// true 表示当前实例已接受布局；不表示文档已就绪或授予后台执行权限。
  /// width/height 已是逻辑像素，不预乘 devicePixelRatio；过期或释放实例返回 false。
  /// visible=false 不隐式恢复、暂停或撤销实例，前后台切换仍显式调用生命周期能力。
  Future<bool> updateViewport(
    WebHostInstance instance,
    WebHostViewport viewport,
  );
}

/// 共享定向消息能力；租约、origin、主帧身份、能力与外网开关均由适配器校验。
/// 默认可信只影响业务策略，不能将任意 frame 提升为可访问桥接的调用者。
abstract interface class WebHostMessagePort {
  /// 按实例绑定唯一处理器；更换或移除时立即撤销旧处理器的请求租约。
  /// 迟到的旧实例解绑不得清理新 generation 或同会话的其他插件。
  /// 适配器先校验平台观察到的精确 origin、主帧及活动文档，再构造消息。
  /// 按完整文档和请求身份绑定 lease；单向事件才可传 null lease。
  /// 卡片与插件各自保留原有准入策略，不能因实现此接口扩大 iframe 能力。
  /// 缺处理器的请求须返回 unavailable，不能将 null 回执当成成功。
  void setMessageHandler(
    WebHostInstance instance,
    WebHostMessageHandler? handler,
  );

  /// 只投递到消息中指定的当前文档；每次异步等待后须重新校验身份和权限。
  /// request 非 null 时只能使用该文档已登记的活动请求，不能凭消息创建新租约。
  /// true 仅表示传输接受；业务执行结果由匹配 request 的回执表达。
  /// 单向事件使用 request=null；拒绝或过期返回 false，传输失败抛 WebHostException。
  /// 构造负载的 FormatException 在进入传输前处理，平台未知异常转为固定失败码。
  Future<bool> dispatchMessage(WebHostMessage message);
}
