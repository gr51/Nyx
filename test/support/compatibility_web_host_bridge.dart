// 以 Pigeon 控制与事件通道模拟 Android 兼容宿主，供卡片组件测试驱动真实视图与脚本请求。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/generated/web_host.g.dart' as web_host;

typedef CompatibilityWebHostControlHandler = Future<Object?> Function(
  String method,
  List<Object?> arguments,
);

const _controlPrefix = 'dev.flutter.pigeon.nyx.NyxWebHostControlApi.';
const _eventPrefix = 'dev.flutter.pigeon.nyx.NyxWebHostEventChannelApi.events.';
const _pluginHostPrefix = 'dev.flutter.pigeon.nyx.NyxPluginHostApi.';
const _pluginCallbackPrefix =
    'dev.flutter.pigeon.nyx.NyxPluginHostCallbackApi.';
const _pluginHostMethods = ['start', 'event', 'generationDelta', 'stop'];
const _pluginDocumentLeaseId = '22222222-2222-2222-2222-222222222222';
const _controlMethods = [
  'getCapabilities',
  'start',
  'stop',
  'syncProjection',
  'syncScriptState',
  'setBackgroundScriptsActive',
  'dispatchScriptEvent',
  'rebuildFrame',
  'destroyFrame',
  'setViewportHeight',
  'measureFrame',
  'completeScriptRequest',
  'cancelScriptRequest',
];

/// 模拟原生侧：平台视图创建时按 viewId 注册 Pigeon 通道，记录命令并按信封回执请求。
final class CompatibilityWebHostBridge {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// 每次卡片控制或插件宿主 start 的请求参数快照；卡片脚本是否注入由
  /// [bridgeScript] 是否为 null 表示。
  final starts = <Map<String, Object?>>[];
  final projections = <Map<String, Object?>>[];
  final commands = <MethodCall>[];
  int stops = 0;

  /// 平台视图创建参数与 start 发生顺序，供调用方核对视图与运行实例一一对应。
  final viewCreations = <Map<String, Object?>>[];
  final startOrder = <int>[];

  /// 插件事件按名称取用；同一 run 的事件保持投递顺序。
  final events = <Map<String, dynamic>>[];

  List<Map<String, dynamic>> named(String name) => [
    for (final event in events)
      if (event['name'] == name) event,
  ];

  /// 额外处理控制命令；返回 null 时使用默认 accepted 回执。
  CompatibilityWebHostControlHandler? onControl;

  /// 启动被接受后自动投递 ready，模拟真实原生视图的挂载结果。
  bool autoReadyOnStart = false;

  final _views = <int>{};
  final _pluginRuntimes = <String>{};
  final runtimeCreations = <String>[];
  final runtimeDisposals = <String>[];
  List<int> get views => List<int>.unmodifiable(_views);
  final _startsByScope = <String, Map<String, Object?>>{};
  final _scopeViews = <String, int>{};
  final _pending = <String, Completer<Object?>>{};
  int _nextRequestId = 0;

  /// 模拟 PlatformView 创建入口；真实 viewId 传给宿主，返回值仅为 textureId。
  void installPlatformViews() {
    _installPluginRuntimeManager();
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      final args = call.arguments as Map;
      if (call.method == 'resize') {
        return {'width': args['width'], 'height': args['height']};
      }
      if (call.method != 'create') return null;
      final id = args['id'] as int;
      final creation = Map<String, Object?>.from(args);
      final params = args['params'];
      if (params is ByteData) {
        creation['decodedParams'] = const StandardMessageCodec().decodeMessage(
          params,
        );
      } else if (params is Uint8List) {
        creation['decodedParams'] = const StandardMessageCodec().decodeMessage(
          ByteData.sublistView(params),
        );
      }
      viewCreations.add(creation);
      installView(id);
      return id + 1000;
    });
  }

  /// 直接为已创建的视图注册通道；组合测试走这条入口，不经过 PlatformView。
  void installView(int viewId) {
    if (!_views.add(viewId)) return;
    messenger.setMockMethodCallHandler(
      MethodChannel('$_eventPrefix$viewId', web_host.pigeonMethodCodec),
      (_) async => null,
    );
    for (final method in _controlMethods) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          '$_controlPrefix$method.$viewId',
          web_host.NyxWebHostControlApi.pigeonChannelCodec,
        ),
        (message) =>
            _control(method, viewId, (message as List<Object?>?) ?? const []),
      );
    }
  }

  void _installPluginRuntimeManager() {
    for (final method in ['create', 'dispose']) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          'dev.flutter.pigeon.nyx.NyxPluginRuntimeManagerApi.$method',
          web_host.NyxPluginRuntimeManagerApi.pigeonChannelCodec,
        ),
        (message) async {
          final runtimeId = (message as List<Object?>).single! as String;
          if (method == 'create') {
            runtimeCreations.add(runtimeId);
            _installPluginHost(runtimeId);
          } else {
            runtimeDisposals.add(runtimeId);
          }
          return <Object?>[];
        },
      );
    }
  }

  /// 独立执行通道不使用平台 viewId；surface 只携带既有 runtimeId。
  void _installPluginHost(String runtimeId) {
    _pluginRuntimes.add(runtimeId);
    for (final method in _pluginHostMethods) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          '$_pluginHostPrefix$method.$runtimeId',
          web_host.NyxPluginHostApi.pigeonChannelCodec,
        ),
        (message) => _pluginHost(
          method,
          runtimeId,
          (message as List<Object?>?) ?? const [],
        ),
      );
    }
  }

  Future<Object?> _pluginHost(
    String method,
    String runtimeId,
    List<Object?> arguments,
  ) async {
    if (method == 'start') {
      final request = arguments.first! as web_host.WebHostPluginStartMessage;
      starts.add(<String, Object?>{
        'runtimeId': runtimeId,
        'sessionId': request.sessionId,
        'instanceId': request.instanceId,
        'sessionEpoch': request.sessionEpoch,
        'epoch': request.sessionEpoch,
        'run': request.run,
        'generation': request.run,
        'entry': request.entry,
        'css': request.css,
        'files': request.files.keys.toList(),
        'capabilities': request.capabilities,
        'contextJson': request.contextJson,
        'initialState': request.initialState,
      });
    } else if (method == 'event') {
      events.add(
        jsonDecode(arguments.first! as String) as Map<String, dynamic>,
      );
    } else if (method == 'stop') {
      stops++;
    }
    return <Object?>[];
  }

  /// 向最近一次插件执行实例投递 ready，完成文档租约登记；不要求有 surface。
  Future<void> readyPluginLatest() async {
    final start = starts.last;
    final runtimeId = start['runtimeId']! as String;
    final response = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      '${_pluginCallbackPrefix}state.$runtimeId',
      web_host.NyxPluginHostCallbackApi.pigeonChannelCodec.encodeMessage(
        <Object?>[
          jsonEncode({
            'sessionId': start['sessionId'],
            'instanceId': start['instanceId'],
            'sessionEpoch': start['sessionEpoch'],
            'run': start['run'],
            'epoch': start['epoch'],
            'generation': start['generation'],
            'documentLeaseId': _pluginDocumentLeaseId,
            'capability': 'runtime.lifecycle',
            'state': 'ready',
          }),
        ],
      ),
      response.complete,
    );
    final bytes = await response.future;
    if (bytes == null) return;
    final reply = web_host.NyxPluginHostCallbackApi.pigeonChannelCodec
        .decodeMessage(bytes);
    if (reply is List<Object?> && reply.length > 1) {
      throw PlatformException(
        code: reply[0]! as String,
        message: reply[1] as String?,
        details: reply[2],
      );
    }
  }

  Future<Object?> _control(
    String method,
    int viewId,
    List<Object?> arguments,
  ) async {
    commands.add(MethodCall(method, _argumentsOf(method, viewId, arguments)));
    final custom = await onControl?.call(method, arguments);
    if (custom != null) return custom;
    if (method == 'getCapabilities') {
      return <Object?>[
        web_host.WebHostCapabilitiesMessage(backgroundScriptProtocol: 1),
      ];
    }
    if (method == 'measureFrame') {
      return <Object?>[
        web_host.WebHostFrameMeasurementResult(
          result: _accepted(_scopeOf(arguments)),
          height: 100,
          viewportHeight: 600,
        ),
      ];
    }
    if (method == 'completeScriptRequest') {
      final reply = arguments.first! as web_host.WebHostScriptReplyMessage;
      _settle(reply);
      return <Object?>[_accepted(reply.scope)];
    }
    if (method == 'cancelScriptRequest') {
      final request =
          arguments.first! as web_host.WebHostScriptCancellationRequest;
      final pending = _pending.remove(request.request.requestLeaseId);
      pending?.completeError(
        PlatformException(code: _revocationCode(request.reason)),
      );
      return <Object?>[_accepted(request.scope)];
    }
    return <Object?>[_accepted(_scopeOf(arguments))];
  }

  Object? _argumentsOf(String method, int viewId, List<Object?> arguments) {
    if (method == 'start') {
      startOrder.add(viewId);
      final request = arguments.first! as web_host.WebHostStartRequest;
      final start = <String, Object?>{
        'viewId': viewId,
        'sessionId': request.scope.sessionId,
        'epoch': request.scope.epoch,
        'generation': request.scope.generation,
        'bridgeScript': request.bridgeScript,
        'externalResourcesEnabled': request.externalResourcesEnabled,
        'enabledScriptMethods': request.enabledScriptMethods,
        'backgroundScripts': request.backgroundScripts,
        'frames': [
          for (final frame in request.frames)
            {
              'id': frame.id,
              'document': frame.document,
              'selection': frame.selection,
              'messageIndex': frame.messageIndex,
            },
        ],
      };
      starts.add(start);
      _startsByScope[_scopeKey(request.scope)] = start;
      _scopeViews[_scopeKey(request.scope)] = viewId;
      if (autoReadyOnStart) {
        scheduleMicrotask(() => unawaited(signal(start, 'ready')));
      }
      return start;
    }
    if (method == 'syncProjection') {
      final request = arguments.first! as web_host.WebHostProjectionRequest;
      final projection = <String, Object?>{
        'revision': request.revision,
        'frames': [
          for (final frame in request.frames)
            {
              'id': frame.id,
              'document': frame.document,
              'selection': frame.selection,
              'messageIndex': frame.messageIndex,
            },
        ],
      };
      projections.add(projection);
      return projection;
    }
    if (method == 'syncScriptState') {
      final scope = arguments.first! as web_host.WebHostScopeMessage;
      final stateJson = arguments[1]! as String;
      return <String, Object?>{
        'sessionId': scope.sessionId,
        'epoch': scope.epoch,
        'generation': scope.generation,
        'state': jsonDecode(stateJson),
        'bridgeScript': arguments[2],
      };
    }
    if (method == 'stop') {
      stops++;
      return _scopeFields(arguments.first! as web_host.WebHostScopeMessage);
    }
    if (method == 'destroyFrame' || method == 'rebuildFrame') {
      final scope = arguments.first! as web_host.WebHostScopeMessage;
      return <String, Object?>{..._scopeFields(scope), 'id': arguments[1]};
    }
    if (method == 'completeScriptRequest') {
      return <String, Object?>{
        'outcome': (arguments.first! as web_host.WebHostScriptReplyMessage)
            .outcome
            .name,
      };
    }
    if (arguments.isNotEmpty) {
      return _scopeFields(_scopeOf(arguments));
    }
    return const <String, Object?>{};
  }

  /// 由原生投递生命周期状态；ready 后宿主会自行同步投影与脚本状态。
  Future<void> signal(Map<String, Object?> start, String state) async {
    final scope = _scopeOfStart(start);
    await _send(
      web_host.WebHostEventMessage(
        scope: scope,
        kind: web_host.WebHostEventKind.state,
        payloadJson: jsonEncode({'state': state}),
      ),
    );
  }

  /// 按启动快照的单一帧投递脚本请求，并等待 completeScriptRequest 回执。
  Future<Object?> request(
    Map<String, Object?> start,
    String method,
    Map<String, Object?> params,
  ) {
    final frame = (start['frames'] as List).single as Map;
    return scriptRequest({
      'sessionId': start['sessionId'],
      'epoch': start['epoch'],
      'generation': start['generation'],
      'id': frame['id'],
      'messageIndex': frame['messageIndex'],
      'selection': frame['selection'],
      'documentUrl':
          'https://aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.invalid/frame/${frame['id']}/1',
      'documentLeaseId': 'b' * 48,
      'revision': 1,
      'requestId': ++_nextRequestId,
      'requestLeaseId': _nextRequestId.toRadixString(16).padLeft(48, '0'),
      'remainingTimeoutMs': 30000,
      'method': method,
      'params': params,
    });
  }

  /// 按完整信封投递脚本请求；[message] 需携带帧、租约与请求身份。
  Future<Object?> scriptRequest(Map<String, Object?> message) {
    final refused = _refuseUnnegotiated(message);
    if (refused != null) return Future<Object?>.error(refused);
    final leaseId = message['requestLeaseId']! as String;
    final pending = Completer<Object?>();
    pending.future.ignore();
    _pending[leaseId] = pending;
    final document = _documentOf(message);
    final request = web_host.WebHostScriptRequestIdentity(
      document: document,
      requestId: message['requestId']! as int,
      requestLeaseId: leaseId,
    );
    unawaited(
      _send(
        web_host.WebHostEventMessage(
          scope: _scopeOfMessage(message),
          kind: web_host.WebHostEventKind.scriptRequest,
          payloadJson: jsonEncode(message),
          document: document,
          request: request,
          remainingTimeoutMs: message['remainingTimeoutMs'] as int? ?? 30000,
        ),
      ),
    );
    return pending.future;
  }

  /// 原生只转发启动时协商过的脚本方法；其余方法不进入宿主业务分发。
  PlatformException? _refuseUnnegotiated(Map<String, Object?> message) {
    final start = _startsByScope[_scopeKey(_scopeOfMessage(message))];
    final enabled = start?['enabledScriptMethods'];
    if (enabled is List && enabled.contains(message['method'])) return null;
    return PlatformException(code: 'unavailable');
  }

  /// 投递原生撤销事件；原生先按自身租约结束等待，再通知宿主撤销。
  Future<void> revoke(Map<String, Object?> message, String reason) async {
    final pending = _pending.remove(message['requestLeaseId']);
    final document = _documentOf(message);
    await _send(
      web_host.WebHostEventMessage(
        scope: _scopeOfMessage(message),
        kind: web_host.WebHostEventKind.scriptRequestRevoked,
        payloadJson: jsonEncode({...message, 'reason': reason}),
        document: document,
        request: web_host.WebHostScriptRequestIdentity(
          document: document,
          requestId: message['requestId']! as int,
          requestLeaseId: message['requestLeaseId']! as String,
        ),
        revocationReason: _revocationReason(reason),
      ),
    );
    pending?.completeError(PlatformException(code: reason));
  }

  Future<void> _send(web_host.WebHostEventMessage event) =>
      messenger.handlePlatformMessage(
        '$_eventPrefix${_viewOfScope(event.scope)}',
        web_host.pigeonMethodCodec.encodeSuccessEnvelope(event),
        (_) {},
      );

  int _viewOfScope(web_host.WebHostScopeMessage scope) {
    final viewId = _scopeViews[_scopeKey(scope)];
    if (viewId == null) {
      throw StateError('未注册兼容视图: ${_scopeKey(scope)}');
    }
    return viewId;
  }

  web_host.WebHostDocumentIdentity _documentOf(Map<String, Object?> message) {
    final url = message['documentUrl']! as String;
    return web_host.WebHostDocumentIdentity(
      frameId: message['id']! as String,
      documentUrl: url,
      documentLeaseId: message['documentLeaseId']! as String,
      revision: message['revision']! as int,
      origin: Uri.parse(url).origin,
      isMainFrame: false,
    );
  }

  web_host.WebHostScopeMessage _scopeOfMessage(Map<String, Object?> message) =>
      web_host.WebHostScopeMessage(
        sessionId: message['sessionId']! as String,
        epoch: message['epoch']! as int,
        generation: message['generation']! as int,
      );

  web_host.WebHostScopeMessage _scopeOfStart(Map<String, Object?> start) =>
      web_host.WebHostScopeMessage(
        sessionId: start['sessionId']! as String,
        epoch: start['epoch']! as int,
        generation: start['generation']! as int,
      );

  web_host.WebHostScopeMessage _scopeOf(List<Object?> arguments) {
    final first = arguments.first;
    return switch (first) {
      final web_host.WebHostScopeMessage scope => scope,
      final web_host.WebHostStartRequest request => request.scope,
      final web_host.WebHostProjectionRequest request => request.scope,
      final web_host.WebHostScriptReplyMessage reply => reply.scope,
      final web_host.WebHostScriptCancellationRequest request => request.scope,
      _ => throw ArgumentError.value(first),
    };
  }

  web_host.WebHostCommandResult _accepted(web_host.WebHostScopeMessage scope) =>
      web_host.WebHostCommandResult(
        scope: scope,
        outcome: web_host.WebHostCommandOutcome.accepted,
      );

  void _settle(web_host.WebHostScriptReplyMessage reply) {
    final pending = _pending.remove(reply.request.requestLeaseId);
    if (pending == null) return;
    if (reply.outcome == web_host.WebHostReplyOutcome.completed) {
      final raw = reply.resultJson;
      pending.complete(raw == null ? null : jsonDecode(raw));
      return;
    }
    pending.completeError(PlatformException(code: _failureCode(reply.failure)));
  }

  void dispose() {
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    for (final viewId in _views) {
      messenger.setMockMethodCallHandler(
        MethodChannel('$_eventPrefix$viewId', web_host.pigeonMethodCodec),
        null,
      );
      for (final method in _controlMethods) {
        messenger.setMockDecodedMessageHandler<Object?>(
          BasicMessageChannel<Object?>(
            '$_controlPrefix$method.$viewId',
            web_host.NyxWebHostControlApi.pigeonChannelCodec,
          ),
          null,
        );
      }
    }
    for (final runtimeId in _pluginRuntimes) {
      for (final method in _pluginHostMethods) {
        messenger.setMockDecodedMessageHandler<Object?>(
          BasicMessageChannel<Object?>(
            '$_pluginHostPrefix$method.$runtimeId',
            web_host.NyxPluginHostApi.pigeonChannelCodec,
          ),
          null,
        );
      }
    }
    _views.clear();
    _pluginRuntimes.clear();
    for (final method in ['create', 'dispose']) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          'dev.flutter.pigeon.nyx.NyxPluginRuntimeManagerApi.$method',
          web_host.NyxPluginRuntimeManagerApi.pigeonChannelCodec,
        ),
        null,
      );
    }
    _startsByScope.clear();
    _scopeViews.clear();
    _pending.clear();
  }

  static String _scopeKey(web_host.WebHostScopeMessage scope) =>
      '${scope.sessionId}:${scope.epoch}:${scope.generation}';

  static Map<String, Object?> _scopeFields(
    web_host.WebHostScopeMessage scope,
  ) => <String, Object?>{
    'sessionId': scope.sessionId,
    'epoch': scope.epoch,
    'generation': scope.generation,
  };

  static web_host.WebHostRevocationReason _revocationReason(String reason) =>
      switch (reason) {
        'cancelled' => web_host.WebHostRevocationReason.cancelled,
        'timeout' => web_host.WebHostRevocationReason.timeout,
        'unavailable' => web_host.WebHostRevocationReason.unavailable,
        'closed' => web_host.WebHostRevocationReason.closed,
        _ => web_host.WebHostRevocationReason.stale,
      };

  static String _revocationCode(web_host.WebHostRevocationReason reason) =>
      switch (reason) {
        web_host.WebHostRevocationReason.cancelled => 'cancelled',
        web_host.WebHostRevocationReason.timeout => 'timeout',
        web_host.WebHostRevocationReason.unavailable => 'unavailable',
        web_host.WebHostRevocationReason.closed => 'closed',
        web_host.WebHostRevocationReason.stale => 'stale',
      };

  static String _failureCode(web_host.WebHostFailureMessage? failure) =>
      switch (failure?.code) {
        web_host.WebHostFailureCode.unavailable => 'unavailable',
        web_host.WebHostFailureCode.busy => 'busy',
        web_host.WebHostFailureCode.stale => 'stale',
        web_host.WebHostFailureCode.invalidInput => 'invalid_input',
        web_host.WebHostFailureCode.inputTooLarge => 'input_too_large',
        web_host.WebHostFailureCode.forbidden => 'forbidden',
        web_host.WebHostFailureCode.limit => 'resource_limit',
        web_host.WebHostFailureCode.timeout => 'timeout',
        web_host.WebHostFailureCode.closed => 'closed',
        web_host.WebHostFailureCode.rendererGone => 'renderer_gone',
        web_host.WebHostFailureCode.notFound => 'not_found',
        web_host.WebHostFailureCode.conflict => 'conflict',
        web_host.WebHostFailureCode.saveFailed => 'save_failed',
        web_host.WebHostFailureCode.denied => 'denied',
        web_host.WebHostFailureCode.failed => 'failed',
        null => 'failed',
      };
}
