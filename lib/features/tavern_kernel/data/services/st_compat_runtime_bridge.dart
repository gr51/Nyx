// 连接酒馆 WebView 通道与会话宿主端口，隔离文档租约并转发后端请求和流式响应。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'jsr_compat_bridge_script.dart';
import 'kernel_host_bridge.dart';
import 'st_compat_backend_contract.dart';

/// 目录必须是安装器发布在 Android filesDir 下的已校验公开资源目录。
/// dispatch 负责对齐 TH 参数与真实 Core 服务；提交及付费请求前必须检查 lease。
/// backendForLease 创建绑定该请求租约的端口，禁止复用无撤销保护的写入闭包。
/// loadState 返回 revision、TH include_swipes 消息、作用域 variables 与 context。
/// dispatch 的 chat.* / vars.set 必须校验 expectedRevision，按文档租约和 opId
/// 幂等持久化后返回 {revision: 新版本}；state.flush 等待此前所有提交落盘。
/// generate.start/raw 接收 config 与 injectedPrompts；generate.cancel 按 ID 取消。
/// JS 发出 requested/started/ended；Core 的增量事件通过 signals 按 TH 参数推送。
final class StCompatWebViewConfiguration {
  const StCompatWebViewConfiguration({
    required this.publicRoot,
    required this.loadState,
    required this.dispatch,
    this.backendForLease,
    this.dependencyRoot,
    this.remoteAllowlist = const {},
    this.signals,
  });

  final String publicRoot;
  final String? dependencyRoot;
  final Map<String, String> remoteAllowlist;
  final Future<Map<String, Object?>> Function(KernelWriteLease lease) loadState;
  final Future<Object?> Function(
    String method,
    Map<String, Object?> params,
    KernelWriteLease lease,
  )
  dispatch;
  final StCompatBackendContract Function(KernelWriteLease lease)?
  backendForLease;

  /// 仅推送来自其他来源的事件，避免把脚本自己发出的事件反射回同一文档。
  final Stream<StCompatRuntimeSignal>? signals;
}

final class StCompatRuntimeSignal {
  const StCompatRuntimeSignal.event(String event, List<Object?> args)
    : method = 'events.dispatch',
      value = const {},
      event = event,
      args = args;
  const StCompatRuntimeSignal.reset(this.value)
    : method = 'state.reset',
      event = null,
      args = const [];

  final String method;
  final Map<String, Object?> value;
  final String? event;
  final List<Object?> args;
}

final class StCompatRuntimeBridge {
  StCompatRuntimeBridge({
    required this.channel,
    required this.sessionId,
    required this.version,
    required this.configuration,
    required this.onEvent,
  }) {
    channel.setMethodCallHandler(_handle);
    _signals = configuration.signals?.listen(
      (signal) => unawaited(_push(signal)),
      onError: (Object error, StackTrace stackTrace) {
        if (_closed) return;
        _revoke();
        onEvent('syncFailed', const {});
      },
    );
  }

  final MethodChannel channel;
  final String sessionId;
  final String version;
  final StCompatWebViewConfiguration configuration;
  final void Function(String event, Map<Object?, Object?> input) onEvent;
  StreamSubscription<StCompatRuntimeSignal>? _signals;
  KernelWriteLease? _documentLease;
  String? _documentId;
  bool _closed = false;
  final Map<String, KernelWriteLease> _requests = {};
  final Map<String, StreamIterator<Uint8List>> _streams = {};

  static Map<String, Object?> _object(Object? value) {
    if (value is! Map || value.keys.any((key) => key is! String)) {
      throw PlatformException(code: 'invalid');
    }
    return value.cast<String, Object?>();
  }

  Future<Object?> _handle(MethodCall call) async {
    try {
      if (_closed) throw PlatformException(code: 'unavailable');
      final input = _object(call.arguments);
      if (input['sessionId'] != sessionId) {
        throw PlatformException(code: 'stale');
      }
      if (call.method == 'prepareDocument') {
        _revoke();
        final id = input['documentId'];
        if (id is! String || id.isEmpty)
          throw PlatformException(code: 'invalid');
        _documentId = id;
        final lease = KernelWriteLease(
          isCurrent: () => !_closed && _documentId == id,
        );
        _documentLease = lease;
        final state = await configuration.loadState(lease);
        lease.check();
        return JsrCompatBridgeScript(version: version)
            .generate(initialState: state);
      }
      if (call.method == 'event') {
        final event = input['event'];
        if (event is! String) throw PlatformException(code: 'invalid');
        if (const {
          'suspended',
          'rendererGone',
          'loadFailed',
          'disposed',
          'navigating',
        }.contains(event))
          _revoke();
        onEvent(event, input);
        return null;
      }
      if (call.method != 'request') throw MissingPluginException();
      if (input['documentId'] != _documentId || _documentLease == null) {
        throw PlatformException(code: 'stale');
      }
      final lease = KernelWriteLease(parent: _documentLease);
      lease.check();
      final method = input['method'];
      final params = _object(input['params']);
      if (method == 'http.request') return await _http(params, lease);
      if (method == 'http.cancel') {
        try {
          final id = params['requestId'];
          _requests.remove(id)?.cancel();
          final stream = _streams.remove(id);
          await stream?.cancel();
          return null;
        } finally {
          lease.cancel();
        }
      }
      if (method is! String) throw PlatformException(code: 'invalid');
      try {
        final result = await configuration.dispatch(method, params, lease);
        lease.check();
        return result;
      } finally {
        lease.cancel();
      }
    } on PlatformException {
      rethrow;
    } catch (_) {
      // 不向脚本暴露文件路径、连接信息或原始业务异常。
      throw PlatformException(code: 'unavailable');
    }
  }

  Future<Map<String, Object?>> _http(
    Map<String, Object?> input,
    KernelWriteLease lease,
  ) async {
    final factory = configuration.backendForLease;
    if (factory == null) throw PlatformException(code: 'unavailable');
    final id = input['requestId'];
    if (id is! String ||
        id.isEmpty ||
        id.length > 128 ||
        _requests.containsKey(id) ||
        _requests.length >= 64) {
      throw PlatformException(code: 'limit');
    }
    final headers = _object(input['headers']);
    String? header(String key) {
      for (final entry in headers.entries) {
        if (entry.key.toLowerCase() == key && entry.value is String)
          return entry.value as String;
      }
      return null;
    }

    Uint8List? decode(Object? value, int limit) {
      if (value == null) return null;
      if (value is! String || value.length > ((limit + 2) ~/ 3) * 4) {
        throw PlatformException(code: 'limit');
      }
      final bytes = base64Decode(value);
      if (bytes.length > limit) throw PlatformException(code: 'limit');
      return bytes;
    }

    final method = input['method'], target = input['target'];
    if (method is! String || target is! String)
      throw PlatformException(code: 'invalid');
    final form = input['avatarForm'] == null
        ? null
        : _object(input['avatarForm']);
    final body = decode(
      input['body'],
      StCompatBackendContract.maxUploadJsonBytes,
    );
    final avatarBytes = decode(
      form?['bytes'],
      StCompatBackendContract.maxUploadBytes,
    );
    final overwriteName = form?['overwriteName'];
    if (overwriteName != null && overwriteName is! String)
      throw PlatformException(code: 'invalid');
    _requests[id] = lease;
    var streaming = false;
    try {
      lease.check();
      final response = await factory(lease).handle(
        method: method,
        target: target,
        contentType: header('content-type'),
        csrfToken: header('x-csrf-token'),
        body: body,
        avatarForm: avatarBytes == null
            ? null
            : StCompatAvatarForm(
                bytes: avatarBytes,
                overwriteName: overwriteName as String?,
              ),
      );
      lease.check();
      if (response.stream != null) {
        final iterator = StreamIterator(response.stream!);
        _streams[id] = iterator;
        streaming = true;
        final document = _documentId!;
        // JS 在请求开始时登记流，即使首块先于响应元数据到达也不会丢失。
        Timer.run(() => unawaited(_pump(id, document, iterator, lease)));
        return {
          'status': response.status,
          'headers': response.headers,
          'stream': true,
        };
      }
      final bytes = response.bytes ?? Uint8List(0);
      if (bytes.length > StCompatBackendContract.maxAssetBytes)
        throw PlatformException(code: 'limit');
      return {
        'status': response.status,
        'headers': response.headers,
        'body': base64Encode(bytes),
      };
    } finally {
      if (!streaming) {
        if (identical(_requests[id], lease)) _requests.remove(id);
        lease.cancel();
      }
    }
  }

  Future<void> _pump(
    String id,
    String document,
    StreamIterator<Uint8List> iterator,
    KernelWriteLease lease,
  ) async {
    var total = 0;
    Future<void> chunk({
      Uint8List? bytes,
      bool done = false,
      bool failed = false,
    }) async {
      lease.check();
      await channel.invokeMethod<void>('httpChunk', {
        'documentId': document,
        'requestId': id,
        'body': bytes == null ? '' : base64Encode(bytes),
        'done': done,
        'error': failed,
      });
    }

    try {
      while (await iterator.moveNext()) {
        lease.check();
        final bytes = iterator.current;
        total += bytes.length;
        if (total > 16 * 1024 * 1024) throw PlatformException(code: 'limit');
        for (var offset = 0; offset < bytes.length; offset += 64 * 1024) {
          final end = offset + 64 * 1024;
          await chunk(
            bytes: Uint8List.sublistView(
              bytes,
              offset,
              end < bytes.length ? end : bytes.length,
            ),
          );
        }
      }
      await chunk(done: true);
    } catch (_) {
      if (lease.isCurrent) {
        try {
          await chunk(done: true, failed: true);
        } catch (_) {
          /* 宿主已关闭。 */
        }
      }
    } finally {
      try {
        await iterator.cancel();
      } catch (_) {
        /* 取消失败不恢复旧租约。 */
      }
      if (identical(_streams[id], iterator)) _streams.remove(id);
      if (identical(_requests[id], lease)) _requests.remove(id);
      lease.cancel();
    }
  }

  Future<void> _push(StCompatRuntimeSignal signal) async {
    final document = _documentId;
    if (_closed || document == null || _documentLease?.isCurrent != true)
      return;
    try {
      await channel.invokeMethod<void>('push', {
        'documentId': document,
        'method': signal.method,
        'value': signal.event == null
            ? signal.value
            : {'event': signal.event, 'args': signal.args},
      });
    } catch (_) {
      if (!_closed && _documentId == document) {
        _revoke();
        onEvent('syncFailed', const {});
      }
    }
  }

  Future<void> setForeground(bool foreground) async {
    if (!foreground) _revoke();
    await channel.invokeMethod<void>('setForeground', {
      'foreground': foreground,
    });
  }

  Future<bool> goBack() async =>
      await channel.invokeMethod<bool>('goBack') ?? false;
  Future<void> hideKeyboard() => channel.invokeMethod<void>('hideKeyboard');

  void _revoke() {
    _documentLease?.cancel();
    _documentLease = null;
    _documentId = null;
    for (final lease in _requests.values) {
      lease.cancel();
    }
    _requests.clear();
    for (final iterator in _streams.values) {
      unawaited(iterator.cancel().catchError((Object _) {}));
    }
    _streams.clear();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _revoke();
    channel.setMethodCallHandler(null);
    try {
      await _signals?.cancel();
    } catch (_) {
      /* 事件源关闭失败仍继续销毁平台视图。 */
    }
    try {
      await channel.invokeMethod<void>('dispose');
    } catch (_) {
      /* 平台视图可先销毁。 */
    }
  }
}
