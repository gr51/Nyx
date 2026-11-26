// 封装独立兼容平台视图的租约、消息重建、视口测高与固定只读镜像探针。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'compatibility_assets.dart';
import 'compatibility_failure.dart';
import 'compatibility_projection.dart';

const compatibilitySurfaceViewType = 'app.nyx/compatibility_surface';

enum CompatibilitySurfaceState { detached, loading, ready, failed, disposed }

class CompatibilityFrameMeasurement {
  const CompatibilityFrameMeasurement({
    required this.height,
    required this.viewportHeight,
  });

  /// CSS 像素；宿主内滚动，单个 frame 高度上限为 32768。
  final double height;
  final double viewportHeight;
}

class CompatibilityFakeMirror {
  const CompatibilityFakeMirror({
    required this.mode,
    required this.counter,
    required this.messageCount,
  });

  final String mode;
  final int counter;
  final int messageCount;
}

/// 主会话可用 AndroidView(viewType: compatibilitySurfaceViewType) 接入；
/// onPlatformViewCreated 调 attach。当前模块不创建页面或引用聊天模型。
/// 每个 sessionId 至多一个已 attach 的实例，原生同时执行同样的租约检查。
class CompatibilitySurface {
  CompatibilitySurface({
    required this.sessionId,
    required this.epoch,
    required this._projection,
    required this.assets,
    required this.isCurrent,
  }) {
    if (!isCompatibilityIdentifier(sessionId) ||
        epoch < 0 || epoch > 9007199254740991) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
  }

  final String sessionId;
  final int epoch;
  final CompatibilityAssets assets;
  final bool Function() isCurrent;
  CompatibilityProjection _projection;
  static final _leases = <String, CompatibilitySurface>{};
  final _state = ValueNotifier(CompatibilitySurfaceState.detached);
  ValueListenable<CompatibilitySurfaceState> get state => _state;
  CompatibilityIssue? failure;
  MethodChannel? _channel;
  var _generation = 0;
  var _disposed = false;
  var _starting = false;

  bool get _current => !_disposed && _channel != null && isCurrent();
  bool get _ready => _current && _state.value == CompatibilitySurfaceState.ready;
  Map<String, Object> get _scope => {
    'sessionId': sessionId,
    'epoch': epoch,
    'generation': _generation,
  };

  /// 返回 false 表示已挂载、租约冲突、过期或原生不可用；failure 给出分类。
  Future<bool> attach(int viewId) async {
    if (_disposed || _channel != null || _starting || !isCurrent()) {
      return false;
    }
    if (viewId < 0) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    if (_leases.containsKey(sessionId)) {
      failure = CompatibilityIssue.busy;
      return false;
    }
    _leases[sessionId] = this;
    final channel = MethodChannel('$compatibilitySurfaceViewType/$viewId');
    _channel = channel;
    channel.setMethodCallHandler(_receive);
    return _start();
  }

  /// 新投影使旧 frame、镜像及测高回调全部失效；保留同一个会话 surface。
  Future<bool> replaceProjection(CompatibilityProjection projection) async {
    if (!_current || _starting) {
      return false;
    }
    _projection = projection;
    return _start();
  }

  Future<bool> _start() async {
    if (!_current || _starting) {
      return false;
    }
    _starting = true;
    final generation = ++_generation;
    failure = null;
    _state.value = CompatibilitySurfaceState.loading;
    try {
      final channel = _channel;
      if (!_current || channel == null || _generation != generation) {
        return false;
      }
      final accepted = await channel.invokeMethod<Object?>('start', {
        ..._scope,
        'frames': [
          for (final frame in _projection.frames)
            {'id': frame.messageId, 'document': frame.document},
        ],
        'files': assets.files,
        'aliases': assets.aliases,
      });
      if (!_current || _generation != generation) {
        return false;
      }
      if (accepted != true || _state.value == CompatibilitySurfaceState.failed) {
        failure = CompatibilityIssue.failed;
        _state.value = CompatibilitySurfaceState.failed;
        return false;
      }
      return true;
    } on MissingPluginException {
      return _startFailure(generation, CompatibilityIssue.unavailable);
    } on PlatformException catch (error) {
      return _startFailure(generation, _issue(error.code));
    } finally {
      _starting = false;
    }
  }

  bool _startFailure(int generation, CompatibilityIssue issue) {
    if (_current && _generation == generation) {
      failure = issue;
      _state.value = CompatibilitySurfaceState.failed;
    }
    return false;
  }

  Future<Object?> _receive(MethodCall call) async {
    final value = call.arguments;
    if (call.method != 'state' || value is! Map || !_current ||
        !_scope.entries.every((entry) => value[entry.key] == entry.value)) {
      return null;
    }
    if (value['state'] == 'ready' &&
        _state.value == CompatibilitySurfaceState.loading) {
      _state.value = CompatibilitySurfaceState.ready;
    } else if (value['state'] == 'failed') {
      failure = CompatibilityIssue.failed;
      _state.value = CompatibilitySurfaceState.failed;
    }
    return null;
  }

  bool _knownFrame(String messageId) =>
      isCompatibilityIdentifier(messageId) &&
      _projection.frames.any((frame) => frame.messageId == messageId);

  /// 未 ready、过期、未知或已销毁的 frame 返回 false。
  Future<bool> destroyFrame(String messageId) async =>
      _knownFrame(messageId) &&
      await _command('destroyFrame', {'id': messageId}) == true;

  /// 从当前投影原文重建；frame 被 destroy 后也可以重建。
  Future<bool> rebuildFrame(String messageId) async =>
      _knownFrame(messageId) &&
      await _command('rebuildFrame', {'id': messageId}) == true;

  /// CSS 像素；同步更新所有 frame 的 --TH-viewport-height（1vh）。
  Future<bool> setViewportHeight(double height) async {
    if (!height.isFinite || height < 1 || height > 8192) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    return await _command('setViewportHeight', {'height': height}) == true;
  }

  /// 尚未加载、已销毁、过期或平台失败返回 null；尺寸仅用于原型诊断。
  Future<CompatibilityFrameMeasurement?> measureFrame(String messageId) async {
    if (!_knownFrame(messageId)) {
      return null;
    }
    final result = await _command('measureFrame', {'id': messageId});
    if (result is! Map || result.length != 2) {
      return null;
    }
    final height = result['height'];
    final viewport = result['viewportHeight'];
    if (height is! num || viewport is! num ||
        !height.isFinite || !viewport.isFinite ||
        height < 1 || height > 32768 || viewport < 1 || viewport > 8192) {
      return null;
    }
    return CompatibilityFrameMeasurement(
      height: height.toDouble(),
      viewportHeight: viewport.toDouble(),
    );
  }

  /// 在宿主 JS 中同步调用 frame.TavernHelper 的只读 fake API 后返回结果。
  /// 镜像固定为合成数据，不接入真实会话、变量内核、凭据或模型服务。
  Future<CompatibilityFakeMirror?> readFakeMirror(String messageId) async {
    if (!_knownFrame(messageId)) {
      return null;
    }
    final result = await _command('readFakeMirror', {'id': messageId});
    if (result is! Map || result.length != 3 ||
        result['mode'] != 'offline' || result['counter'] != 1 ||
        result['messageCount'] != 1) {
      return null;
    }
    return const CompatibilityFakeMirror(
      mode: 'offline', counter: 1, messageCount: 1,
    );
  }

  Future<Object?> _command(String method, Map<String, Object> values) async {
    if (!_ready) {
      return null;
    }
    final generation = _generation;
    try {
      final result = await _channel!.invokeMethod<Object?>(method, {
        ..._scope, ...values,
      });
      return _ready && generation == _generation ? result : null;
    } on MissingPluginException {
      if (_current && _generation == generation) {
        failure = CompatibilityIssue.unavailable;
      }
      return null;
    } on PlatformException catch (error) {
      if (_current && _generation == generation) {
        failure = _issue(error.code);
      }
      return null;
    }
  }

  static CompatibilityIssue _issue(String code) => switch (code) {
    'busy' => CompatibilityIssue.busy,
    'unavailable' => CompatibilityIssue.unavailable,
    'input_too_large' => CompatibilityIssue.inputTooLarge,
    'invalid_input' => CompatibilityIssue.invalidInput,
    _ => CompatibilityIssue.failed,
  };

  void detach() {
    final channel = _channel;
    final scope = _scope;
    _channel = null;
    _generation++;
    if (identical(_leases[sessionId], this)) {
      _leases.remove(sessionId);
    }
    if (channel != null) {
      channel.setMethodCallHandler(null);
      unawaited(channel.invokeMethod<void>('stop', scope).catchError((Object _) {}));
    }
    if (!_disposed) {
      _state.value = CompatibilitySurfaceState.detached;
    }
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    detach();
    _state.value = CompatibilitySurfaceState.disposed;
    _state.dispose();
  }
}
