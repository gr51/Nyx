// 管理单会话卡片面的租约、动态投影、点击提案和释放。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'compatibility_action.dart';
import 'compatibility_assets.dart';
import 'compatibility_failure.dart';
import 'compatibility_projection.dart';

const compatibilitySurfaceViewType = 'app.nyx/compatibility_surface';

enum CompatibilitySurfaceState { detached, loading, ready, failed, disposed }

class CompatibilityDocumentStatus {
  const CompatibilityDocumentStatus({required this.messageId, this.issues = const []});
  final String messageId;
  final List<CompatibilityDocumentIssue> issues;
}

class CompatibilityFrameMeasurement {
  const CompatibilityFrameMeasurement({required this.height, required this.viewportHeight});
  final double height;
  final double viewportHeight;
}

/// 保留旧探针返回类型；真实会话面不再构造或公开合成镜像。
class CompatibilityFakeMirror {
  const CompatibilityFakeMirror({required this.mode, required this.counter, required this.messageCount});
  final String mode;
  final int counter;
  final int messageCount;
}

class CompatibilitySurface {
  CompatibilitySurface({
    required this.sessionId,
    required this.epoch,
    required CompatibilityProjection projection,
    required this.assets,
    required this.isCurrent,
    this.onAction,
  }) : _projection = projection {
    if (!isCompatibilityIdentifier(sessionId) || epoch < 0 || epoch > 9007199254740991) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
  }

  final String sessionId;
  final int epoch;
  final CompatibilityAssets assets;
  final bool Function() isCurrent;
  final ValueChanged<CompatibilityAction>? onAction;
  CompatibilityProjection _projection;
  CompatibilityProjection? _sent;
  static final _leases = <String, CompatibilitySurface>{};
  final _state = ValueNotifier(CompatibilitySurfaceState.detached);
  final _diagnosticRevision = ValueNotifier(0);
  ValueListenable<CompatibilitySurfaceState> get state => _state;
  ValueListenable<int> get diagnosticRevision => _diagnosticRevision;
  List<CompatibilityDocumentStatus> documents = const [];
  CompatibilityIssue? failure;
  MethodChannel? _channel;
  Future<bool>? _syncing;
  int _generation = 0;
  int _revision = 1;
  int _sentRevision = 0;
  bool _disposed = false;
  bool _starting = false;

  bool get _current => !_disposed && _channel != null && isCurrent();
  bool get _ready => _current && _state.value == CompatibilitySurfaceState.ready;
  Map<String, Object> get _scope => {
    'sessionId': sessionId, 'epoch': epoch, 'generation': _generation,
  };

  Future<bool> attach(int viewId) async {
    if (_disposed || _channel != null || _starting || !isCurrent()) return false;
    if (viewId < 0) throw const CompatibilityException(CompatibilityIssue.invalidInput);
    if (_leases.containsKey(sessionId)) {
      failure = CompatibilityIssue.busy;
      _state.value = CompatibilitySurfaceState.failed;
      return false;
    }
    _leases[sessionId] = this;
    _channel = MethodChannel('$compatibilitySurfaceViewType/$viewId');
    _channel!.setMethodCallHandler(_receive);
    return _start();
  }

  /// 加载中也记录最新投影；串行合并快速变化，不能让迟到的旧正文覆盖新回复。
  Future<bool> replaceProjection(CompatibilityProjection projection) {
    if (_disposed || !isCurrent()) return Future.value(false);
    _projection = projection;
    if (!_ready) return Future.value(_state.value != CompatibilitySurfaceState.failed);
    return _sync();
  }

  Future<bool> _sync() {
    final running = _syncing;
    if (running != null) return running;
    final completion = Completer<bool>();
    _syncing = completion.future;
    unawaited(() async {
      var accepted = true;
      try {
        while (_ready && !(_sent?.sameAs(_projection) ?? false)) {
          final projection = _projection;
          final generation = _generation;
          final revision = ++_revision;
          final result = await _channel!.invokeMethod<Object?>('syncProjection', {
            ..._scope,
            'revision': revision,
            'frames': [for (final frame in projection.frames) frame.toPlatform()],
          });
          if (!_ready || _generation != generation || result != true) {
            accepted = false;
            break;
          }
          _sent = projection;
          _sentRevision = revision;
        }
      } on MissingPluginException {
        accepted = false;
        if (_current) _fail(CompatibilityIssue.unavailable);
      } on PlatformException catch (error) {
        accepted = false;
        if (_current) _fail(_issue(error.code));
      } finally {
        _syncing = null;
        completion.complete(accepted);
      }
    }());
    return completion.future;
  }

  Future<bool> _start() async {
    if (!_current || _starting) return false;
    _starting = true;
    final generation = ++_generation;
    final projection = _projection;
    _revision = 1;
    _sent = projection;
    _sentRevision = _revision;
    failure = null;
    documents = const [];
    _state.value = CompatibilitySurfaceState.loading;
    try {
      final accepted = await _channel!.invokeMethod<Object?>('start', {
        ..._scope,
        'frames': [for (final frame in projection.frames) frame.toPlatform()],
        'files': assets.files,
        'aliases': assets.aliases,
      });
      if (!_current || generation != _generation) return false;
      if (accepted != true) _fail(CompatibilityIssue.failed);
      return accepted == true && _state.value != CompatibilitySurfaceState.failed;
    } on MissingPluginException {
      if (_current && generation == _generation) _fail(CompatibilityIssue.unavailable);
      return false;
    } on PlatformException catch (error) {
      if (_current && generation == _generation) _fail(_issue(error.code));
      return false;
    } finally {
      _starting = false;
      if (_ready) unawaited(_sync());
    }
  }

  void _fail(CompatibilityIssue issue) {
    failure = issue;
    _state.value = CompatibilitySurfaceState.failed;
  }

  Future<Object?> _receive(MethodCall call) async {
    final value = call.arguments;
    if (value is! Map || !_current ||
        !_scope.entries.every((entry) => value[entry.key] == entry.value)) return null;
    if (call.method == 'state') {
      if (value['state'] == 'ready' && _state.value == CompatibilitySurfaceState.loading) {
        _state.value = CompatibilitySurfaceState.ready;
        unawaited(_sync());
      } else if (value['state'] == 'failed') {
        _fail(_issue(value['reason'] is String ? value['reason'] as String : 'failed'));
      }
    } else if (call.method == 'diagnostics') {
      final encoded = value['frames'];
      if (encoded is! String || encoded.length > 32768 || value['revision'] != _revision) return null;
      try {
        final decoded = jsonDecode(encoded);
        if (decoded is! List || decoded.length > 16) return null;
        final next = <CompatibilityDocumentStatus>[];
        for (final frame in decoded) {
          if (frame is! Map || frame['id'] is! String || frame['issues'] is! List) return null;
          final id = frame['id'] as String;
          if (!_knownFrame(id)) continue;
          next.add(CompatibilityDocumentStatus(messageId: id, issues: List.unmodifiable([
            for (final issue in frame['issues'] as List)
              if (issue == 'missing_resource') CompatibilityDocumentIssue.missingResource
              else if (issue == 'unsupported_document') CompatibilityDocumentIssue.unsupportedDocument
              else if (issue == 'layout_overflow') CompatibilityDocumentIssue.layoutOverflow
              else if (issue == 'load_failed') CompatibilityDocumentIssue.loadFailed,
          ])));
        }
        documents = List.unmodifiable(next);
        _diagnosticRevision.value++;
      } on FormatException {
        // 诊断不携带正文，损坏的非必要报告直接丢弃。
      }
    } else if (call.method == 'cardAction') {
      _proposeAction(value);
    }
    return null;
  }

  void _proposeAction(Map<dynamic, dynamic> value) {
    final callback = onAction;
    final sent = _sent;
    if (callback == null || sent == null || !_ready ||
        value['revision'] != _sentRevision || _sentRevision != _revision) return;
    final kind = switch (value['kind']) {
      'reply' => CompatibilityActionKind.reply,
      'continue' => CompatibilityActionKind.continueReply,
      _ => null,
    };
    final text = value['text'];
    if (kind == null ||
        (kind == CompatibilityActionKind.reply
            ? text is! String || text.trim().isEmpty ||
                text.length > compatibilityReplyTextLimit || text.contains('\u0000')
            : text != null)) return;
    for (final frame in sent.frames) {
      if (frame.messageId == value['id']) {
        callback(CompatibilityAction(frame: frame, kind: kind, text: text as String?));
        return;
      }
    }
  }

  bool _knownFrame(String id) => isCompatibilityIdentifier(id) &&
      _projection.frames.any((frame) => frame.messageId == id);

  Future<bool> destroyFrame(String id) async =>
      _knownFrame(id) && await _command('destroyFrame', {'id': id}) == true;

  Future<bool> rebuildFrame(String id) async =>
      _knownFrame(id) && await _command('rebuildFrame', {'id': id}) == true;

  Future<bool> setViewportHeight(double height) async {
    if (!height.isFinite || height < 1 || height > 8192) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    return await _command('setViewportHeight', {'height': height}) == true;
  }

  Future<CompatibilityFrameMeasurement?> measureFrame(String id) async {
    if (!_knownFrame(id)) return null;
    final result = await _command('measureFrame', {'id': id});
    if (result is! Map || result.length != 2) return null;
    final height = result['height'];
    final viewport = result['viewportHeight'];
    if (height is! num || viewport is! num || !height.isFinite || !viewport.isFinite ||
        height < 1 || height > 32768 || viewport < 1 || viewport > 8192) return null;
    return CompatibilityFrameMeasurement(height: height.toDouble(), viewportHeight: viewport.toDouble());
  }

  /// 静态原型遗留探针已禁用；不会以假数据冒充真实会话。
  Future<CompatibilityFakeMirror?> readFakeMirror(String id) async => null;

  Future<Object?> _command(String method, Map<String, Object> values) async {
    if (!_ready) return null;
    final generation = _generation;
    final revision = _revision;
    try {
      final result = await _channel!.invokeMethod<Object?>(method, {..._scope, ...values});
      return _ready && generation == _generation && revision == _revision ? result : null;
    } on MissingPluginException {
      if (_current && generation == _generation) _fail(CompatibilityIssue.unavailable);
    } on PlatformException catch (error) {
      if (_current && generation == _generation) _fail(_issue(error.code));
    }
    return null;
  }

  static CompatibilityIssue _issue(String code) => switch (code) {
    'busy' => CompatibilityIssue.busy,
    'unavailable' => CompatibilityIssue.unavailable,
    'input_too_large' => CompatibilityIssue.inputTooLarge,
    'invalid_input' => CompatibilityIssue.invalidInput,
    'renderer_gone' => CompatibilityIssue.rendererGone,
    _ => CompatibilityIssue.failed,
  };

  void detach() {
    final channel = _channel;
    final scope = _scope;
    _channel = null;
    _generation++;
    _sent = null;
    _sentRevision = 0;
    documents = const [];
    if (identical(_leases[sessionId], this)) _leases.remove(sessionId);
    if (channel != null) {
      channel.setMethodCallHandler(null);
      unawaited(channel.invokeMethod<void>('stop', scope).catchError((Object _) {}));
    }
    if (!_disposed) _state.value = CompatibilitySurfaceState.detached;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    detach();
    _state.value = CompatibilitySurfaceState.disposed;
    _state.dispose();
    _diagnosticRevision.dispose();
  }
}
