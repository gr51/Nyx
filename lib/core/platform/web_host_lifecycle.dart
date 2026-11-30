// 定义 Web 宿主共享的实例身份、生命周期、视口和可恢复失败，不依赖平台框架。
import 'dart:convert';

/// 每条带状态的命令都属于一次会话挂载；停止旧挂载不得影响新世代。
typedef WebHostScope = ({String sessionId, int epoch, int generation});

/// 同一会话可同时挂载卡片和多个插件；instanceId 由可信宿主分配。
/// 适配器必须同时核对实例和完整 scope，不能只按 sessionId 路由。
/// 卡片沿用 start 的 scope；插件将 sessionEpoch/run 映射为 epoch/generation。
/// instanceId 标识该挂载的宿主实例，不使用作者自报的 frameId 替代。
typedef WebHostInstance = ({WebHostScope scope, String instanceId});

enum WebHostLifecycleState {
  detached,
  loading,
  ready,
  suspended,
  stopping,
  stopped,
  failed,
  disposed,
}

enum WebHostFailureKind {
  unavailable,
  unsupported,
  stale,
  denied,
  invalidInput,
  resourceLimit,
  timeout,
  cancelled,
  rendererGone,
  closed,
  failed,
}

/// 恢复动作只描述宿主能力，不表示可以自动重试业务写入或模型生成。
enum WebHostRecovery { none, retry, remount }

/// code 保留适配器的稳定机器码；不携带平台异常、URL、正文或凭据。
final class WebHostFailure {
  const WebHostFailure(this.code, {this.recovery = WebHostRecovery.none});

  final String code;
  final WebHostRecovery recovery;

  /// 未知平台码统一归为 failed，原始 code 仍供既有消费者判断。
  WebHostFailureKind get kind => switch (code) {
    'unavailable' || 'view_unavailable' => WebHostFailureKind.unavailable,
    'unsupported' || 'unsupported_request' => WebHostFailureKind.unsupported,
    'stale' || 'superseded' => WebHostFailureKind.stale,
    'denied' || 'stale_or_denied' => WebHostFailureKind.denied,
    'invalid_input' || 'invalid_parameters' => WebHostFailureKind.invalidInput,
    'input_too_large' ||
    'response_too_large' ||
    'resource_limit' ||
    'quota_exceeded' ||
    'busy' ||
    'generation_busy' ||
    'event_overflow' => WebHostFailureKind.resourceLimit,
    'timeout' => WebHostFailureKind.timeout,
    'cancelled' || 'generation_cancelled' => WebHostFailureKind.cancelled,
    'renderer_gone' || 'render_process_gone' => WebHostFailureKind.rendererGone,
    'closed' || 'disposed' => WebHostFailureKind.closed,
    _ => WebHostFailureKind.failed,
  };

  @override
  String toString() => 'WebHostFailure(${kind.name}, ${recovery.name})';
}

/// 由平台观察结果发布；启动命令被接受不等于 ready。
/// 渲染进程丢失后先发布 failed；重建须使用新 generation，不能复活旧租约。
final class WebHostLifecycleEvent {
  const WebHostLifecycleEvent({
    required this.instance,
    required this.state,
    this.failure,
  });

  final WebHostInstance instance;
  final WebHostLifecycleState state;
  final WebHostFailure? failure;
}

typedef WebHostLifecycleHandler = void Function(WebHostLifecycleEvent event);

/// 尺寸以逻辑像素计；适配器负责平台像素换算，零尺寸用于尚未完成布局。
/// visible=false 只表示不可见，不授予后台脚本、网络或模型调用权限。
final class WebHostViewport {
  WebHostViewport({
    required this.width,
    required this.height,
    this.devicePixelRatio = 1,
    this.visible = true,
  }) {
    if (!width.isFinite ||
        width < 0 ||
        !height.isFinite ||
        height < 0 ||
        !devicePixelRatio.isFinite ||
        devicePixelRatio <= 0) {
      throw ArgumentError('Invalid Web host viewport');
    }
  }

  final double width;
  final double height;
  final double devicePixelRatio;
  final bool visible;
}

/// 文档身份来自平台观察及宿主签发，不得从作者消息负载中自报。
/// origin 与 isMainFrame 是准入依据；同源子帧仍须显式取得对应文档能力。
final class WebHostDocumentIdentity {
  const WebHostDocumentIdentity({
    required this.instance,
    required this.revision,
    required this.frameId,
    required this.documentUrl,
    required this.documentLeaseId,
    required this.origin,
    required this.isMainFrame,
  });

  final WebHostInstance instance;
  final int revision;
  final String frameId;
  final String documentUrl;
  final String documentLeaseId;
  final String origin;
  final bool isMainFrame;

  /// 通道解码会重新创建值对象；逐字段比较才能核对消息与租约的同一文档。
  /// 相等只证明身份一致，活动状态与业务权限仍须检查 lease.isCurrent()。
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WebHostDocumentIdentity &&
          instance == other.instance &&
          revision == other.revision &&
          frameId == other.frameId &&
          documentUrl == other.documentUrl &&
          documentLeaseId == other.documentLeaseId &&
          origin == other.origin &&
          isMainFrame == other.isMainFrame;

  @override
  int get hashCode => Object.hash(
    instance,
    revision,
    frameId,
    documentUrl,
    documentLeaseId,
    origin,
    isMainFrame,
  );

  @override
  String toString() => 'WebHostDocumentIdentity(<redacted>)';
}

/// 请求身份与文档租约分离；重建、换文档或撤销授权后均不得复用。
typedef WebHostRequestIdentity = ({int requestId, String requestLeaseId});

/// 卡片与插件共用的定向消息；不提供绕过来源和能力校验的广播入口。
/// payload 在构造时递归冻结并校验 JSON 类型及预算，避免异步授权后的负载变更。
/// 预算沿用 Android 消息桥的 256 KiB、24 层与 8192 节点上限；
/// 适配器仍须在解码前对完整信封预检，并应用各业务更严格的配额。
final class WebHostMessage {
  WebHostMessage({
    required this.document,
    required this.eventId,
    required this.name,
    required this.capability,
    required Map<String, Object?> payload,
    this.request,
  }) : payload = _WebHostPayloadSnapshot().freeze(payload);

  final WebHostDocumentIdentity document;
  final String eventId;
  final String name;
  final String capability;
  final Map<String, Object?> payload;

  /// null 为单向事件；非 null 为需要回执且必须绑定活动租约的请求。
  final WebHostRequestIdentity? request;

  @override
  String toString() => 'WebHostMessage(<redacted>)';
}

/// 由可信适配器提供；业务写入须在真正提交点重新检查 isCurrent。
/// isCurrent 同时核对完整实例、活动文档、请求、授权和单调截止时间；
/// 导航、暂停、换处理器、撤权及释放均应立即使对应租约失效。
/// ended 的完成仅通知失效，不代表已经取消处理方启动的异步工作。
/// 被撤销的工作须在实际退出后才归还执行配额，不能仅因 ended 完成而归还。
abstract interface class WebHostMessageLease {
  WebHostDocumentIdentity get document;
  WebHostRequestIdentity get request;
  bool isCurrent();

  /// 单调时钟上的剩余时间；结束或撤销后恒为零。
  Duration get remainingTime;

  /// 正常完成（包括已回执的业务失败）为 null；撤销时给出失效原因。
  /// 完成后 isCurrent() 恒为 false，原请求不能再次用于提交或回执。
  Future<WebHostFailure?> get ended;
}

/// 单向事件的 lease 为 null；请求必须带与消息身份相符的活动 lease。
/// 准入须满足 lease.document == message.document、lease.request == message.request
/// 及 lease.isCurrent()；处理方在最终提交点再次检查，不从 payload 读取身份。
/// 返回值只用于请求回执；失败使用 WebHostException，由消息端口转为安全机器码。
typedef WebHostMessageHandler = Future<Object?> Function(
  WebHostMessage message,
  WebHostMessageLease? lease,
);

/// 先限制遍历成本，再编码核对真实 UTF-8 字节；不调用作者对象的 toJson。
final class _WebHostPayloadSnapshot {
  static const _maxBytes = 256 * 1024;
  static const _maxDepth = 24;
  static const _maxNodes = 8192;
  int _nodes = 0;
  int _stringUnits = 0;

  Map<String, Object?> freeze(Map<String, Object?> value) {
    final snapshot = _copy(value, 0) as Map<String, Object?>;
    if (utf8.encode(jsonEncode(snapshot)).length > _maxBytes) {
      _tooLarge();
    }
    return snapshot;
  }

  Object? _copy(Object? value, int depth) {
    if (++_nodes > _maxNodes) _tooLarge();
    if (value == null || value is bool) return value;
    if (value is String) {
      _countString(value);
      return value;
    }
    if (value is num) {
      if (!value.isFinite) _invalid();
      return value;
    }
    if (value is Map) {
      if (depth >= _maxDepth || value.length > _maxNodes - _nodes) {
        _tooLarge();
      }
      final result = <String, Object?>{};
      for (final entry in value.entries) {
        final key = entry.key;
        if (key is! String) _invalid();
        _countString(key);
        result[key] = _copy(entry.value, depth + 1);
      }
      return Map<String, Object?>.unmodifiable(result);
    }
    if (value is List) {
      if (depth >= _maxDepth || value.length > _maxNodes - _nodes) {
        _tooLarge();
      }
      return List<Object?>.unmodifiable([
        for (final item in value) _copy(item, depth + 1),
      ]);
    }
    _invalid();
  }

  void _countString(String value) {
    _stringUnits += value.length;
    if (_stringUnits > _maxBytes) _tooLarge();
  }

  Never _invalid() => throw const FormatException('Invalid Web host payload');
  Never _tooLarge() =>
      throw const FormatException('Web host payload limit exceeded');
}
