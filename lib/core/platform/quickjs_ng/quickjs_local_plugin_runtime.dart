// 基于 QuickJS-NG 独立 Isolate 的无头插件执行引擎，对齐 WebView 插件生命周期与 SDK RPC 协议。
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../plugin_generation_request.dart';
import 'quickjs_headless_prelude.dart';
import 'quickjs_isolate_runtime.dart';

/// libnyx_qjs.so 不可用时抛出，供上层自动回退到 WebView 运行时。
final class QuickJsLibraryUnavailableException implements Exception {
  const QuickJsLibraryUnavailableException(this.message);

  final String message;

  @override
  String toString() => 'QuickJsLibraryUnavailableException: $message';
}

/// 无头 QuickJS-NG 插件运行实例；由 LocalPluginRuntime 托管生命周期。
final class QuickJsLocalPluginRuntime {
  QuickJsLocalPluginRuntime({
    required this.instanceId,
    required this.entry,
    required this.files,
    required this.capabilities,
    required this.contextSnapshot,
    required this.initialState,
    required this.isCurrent,
    required this.onStorage,
    required this.onReady,
    required this.onFailed,
    this.onSdk,
    this.onGeneration,
    this.maxContextUnits = 16 * 1024 * 1024,
    this.libraryPath = 'libnyx_qjs.so',
  }) : documentLeaseId = _generateUuidV4();

  static final Random _secureRandom = Random.secure();
  static Future<String>? _cachedSdkSource;

  static final RegExp _sdkOperationPattern = RegExp(r'^[A-Za-z][A-Za-z0-9.]*$');
  static final RegExp _storageKeyPattern = RegExp(r'^[A-Za-z0-9_.-]{1,128}$');

  final String instanceId;
  final String entry;
  final Map<String, Uint8List> files;
  final Set<String> capabilities;
  final Map<String, Object?> contextSnapshot;
  final Map<String, String> initialState;
  final bool Function() isCurrent;
  final Future<String?> Function(
    String operation,
    String key,
    String? value,
    bool Function() isCurrent,
  )
  onStorage;
  final Future<Object?> Function(
    String operation,
    Map<String, Object?> arguments,
    bool Function() isDocumentCurrent,
  )?
  onSdk;
  final Future<String> Function(
    PluginGenerationSpec spec,
    bool Function() isCurrent,
    Future<void> cancelled,
    void Function(String delta) publishDelta,
  )?
  onGeneration;
  final void Function(String documentLeaseId) onReady;
  final void Function(String reason) onFailed;
  final int maxContextUnits;
  final String libraryPath;

  final String documentLeaseId;

  QuickJsIsolateRuntime? _runtime;
  final Map<int, Timer> _timers = <int, Timer>{};
  final Queue<Map<String, Object?>> _pendingSdkEvents =
      Queue<Map<String, Object?>>();
  final Completer<void> _activationCompleter = Completer<void>();

  bool _sdkReady = false;
  bool _ready = false;
  bool _hasInvokedSdk = false;
  bool _disposed = false;
  int _sdkPending = 0;
  _HeadlessGenerationRun? _generation;

  bool get isDisposed => _disposed;
  bool get hasInvokedSdk => _hasInvokedSdk;

  static Future<String> _loadSdkSource() {
    final existing = _cachedSdkSource;
    if (existing != null) return existing;
    final future = rootBundle.loadString('assets/plugins/nyx-sdk.js');
    _cachedSdkSource = future;
    future.catchError((Object _) {
      if (identical(_cachedSdkSource, future)) {
        _cachedSdkSource = null;
      }
      return '';
    });
    return future;
  }

  static String _generateUuidV4() {
    final bytes = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      bytes[i] = _secureRandom.nextInt(256);
    }
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int i) => bytes[i].toRadixString(16).padLeft(2, '0');
    return '${hex(0)}${hex(1)}${hex(2)}${hex(3)}-'
        '${hex(4)}${hex(5)}-'
        '${hex(6)}${hex(7)}-'
        '${hex(8)}${hex(9)}-'
        '${hex(10)}${hex(11)}${hex(12)}${hex(13)}${hex(14)}${hex(15)}';
  }

  static Uint8List _randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _secureRandom.nextInt(256);
    }
    return out;
  }

  /// 启动 Worker Isolate、注入 Web API 垫片与插件 ESM 模块并等待 activate 完成。
  Future<void> start() async {
    if (_disposed || !isCurrent()) return;
    final stopwatch = Stopwatch()..start();

    final modules = <String, String>{
      quickJsBootstrapVirtualPath: quickJsBootstrapModule,
    };

    if (capabilities.contains('sdk.invoke')) {
      modules[quickJsSdkVirtualPath] = await _loadSdkSource();
      if (_disposed || !isCurrent()) return;
    }

    for (final file in files.entries) {
      try {
        modules['$quickJsPluginVirtualPrefix${file.key}'] = utf8.decode(
          file.value,
          allowMalformed: false,
        );
      } on FormatException {
        if (file.key == entry) {
          throw const QuickJsEvalException('entry_not_utf8');
        }
      }
    }

    QuickJsIsolateRuntime runtime;
    try {
      runtime = await QuickJsIsolateRuntime.spawn(
        options: QuickJsRuntimeOptions(
          libraryPath: libraryPath,
          modules: modules,
        ),
        onHostInvoke: _handleHostInvoke,
      );
    } on QuickJsEvalException catch (error) {
      if (error.message.startsWith('load_library_failed') ||
          error.message.startsWith('nyx_qjs_create_failed')) {
        throw QuickJsLibraryUnavailableException(error.message);
      }
      rethrow;
    }

    if (_disposed || !isCurrent()) {
      await runtime.dispose();
      return;
    }
    _runtime = runtime;

    await runtime.eval(
      quickJsWebApiPrelude,
      filename: '<nyx-prelude>',
      isModule: false,
    );
    if (_disposed || !isCurrent()) {
      await dispose();
      return;
    }

    final config = <String, Object?>{
      'sdk': capabilities.contains('sdk.invoke'),
      'chat': capabilities.contains('chat.read'),
      'storage': capabilities.contains('storage.local'),
      'generation': capabilities.contains(localPluginGenerationCapability),
      'context': capabilities.contains('chat.read')
          ? contextSnapshot
          : const <String, Object?>{},
      'initialState': capabilities.contains('storage.local')
          ? initialState
          : const <String, String>{},
      'sdkEntry': quickJsSdkVirtualPath,
      'entry': '$quickJsPluginVirtualPrefix$entry',
    };
    final seedB64 = base64Encode(_randomBytes(4096));
    await runtime.eval(
      'globalThis.__nyxConfig = ${jsonEncode(config)};\n'
      'globalThis.__nyxSeedRandomPool(${jsonEncode(seedB64)});',
      filename: '<nyx-config>',
      isModule: false,
    );
    if (_disposed || !isCurrent()) {
      await dispose();
      return;
    }

    await runtime.eval(
      'import ${jsonEncode(quickJsBootstrapVirtualPath)};',
      filename: '<nyx-entry>',
      isModule: true,
    );

    await _activationCompleter.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () => throw const QuickJsEvalException('activation_timeout'),
    );

    if (_disposed || !isCurrent()) {
      await dispose();
      return;
    }
    _ready = true;
    stopwatch.stop();
    debugPrint(
      '[nyx-qjs] started plugin=$instanceId in ${stopwatch.elapsedMilliseconds}ms',
    );
    onReady(documentLeaseId);
  }

  /// 向插件 SDK 传输层投递单向事件；若 SDK 尚未就绪则先缓冲并在 sdkReady 时刷新。
  Future<bool> publishSdk(Map<String, Object?> payload) async {
    if (_disposed || !isCurrent() || !capabilities.contains('sdk.invoke')) {
      return false;
    }
    final encoded = jsonEncode(payload);
    if (encoded.length > maxContextUnits ||
        utf8.encode(encoded).length > maxContextUnits * 4) {
      return false;
    }
    if (!_sdkReady) {
      if (_pendingSdkEvents.length >= 64) return false;
      _pendingSdkEvents.add(payload);
      return true;
    }
    final runtime = _runtime;
    if (runtime == null || runtime.isDisposed) return false;
    try {
      await runtime
          .dispatchEvent(<String, Object?>{
            'kind': 'event',
            'capability': 'sdk.invoke',
            'name': 'sdk.event',
            'payload': payload,
          })
          .timeout(const Duration(seconds: 10));
    } on Exception catch (error) {
      debugPrint('[nyx-qjs] plugin=$instanceId sdk event failed: $error');
      if (!_disposed && isCurrent()) {
        onFailed('event_failed');
      }
      rethrow;
    }
    return !_disposed && isCurrent();
  }

  /// 向插件事件总线投递聊天事件（draft.changed / turn.saved / reply.completed）。
  Future<bool> publishEvent(String name, Map<String, Object?> payload) async {
    if (_disposed ||
        !_ready ||
        !isCurrent() ||
        !capabilities.contains('chat.read')) {
      return false;
    }
    final runtime = _runtime;
    if (runtime == null || runtime.isDisposed) return false;
    try {
      await runtime
          .dispatchEvent(<String, Object?>{
            'kind': 'event',
            'capability': 'chat.read',
            'name': name,
            'payload': payload,
          })
          .timeout(const Duration(seconds: 10));
    } catch (error) {
      debugPrint(
        '[nyx-qjs] plugin=$instanceId chat event=$name failed: $error',
      );
      if (!_disposed && isCurrent()) {
        onFailed('event_failed');
      }
      rethrow;
    }
    return !_disposed && isCurrent();
  }

  Future<void> _flushPendingSdkEvents() async {
    while (!_disposed && _sdkReady && _pendingSdkEvents.isNotEmpty) {
      final next = _pendingSdkEvents.removeFirst();
      final runtime = _runtime;
      if (runtime == null || runtime.isDisposed) return;
      try {
        await runtime
            .dispatchEvent(<String, Object?>{
              'kind': 'event',
              'capability': 'sdk.invoke',
              'name': 'sdk.event',
              'payload': next,
            })
            .timeout(const Duration(seconds: 10));
      } catch (error) {
        debugPrint(
          '[nyx-qjs] plugin=$instanceId flush sdk event failed: $error',
        );
        if (!_disposed && isCurrent()) {
          onFailed('event_failed');
        }
        return;
      }
    }
  }

  Future<Object?> _handleHostInvoke(
    String operation,
    Map<String, Object?> arguments,
  ) async {
    if (_disposed || !isCurrent()) {
      throw const QuickJsHostError('stale_or_denied');
    }

    switch (operation) {
      case 'console':
        final level = arguments['level'] ?? 'log';
        final message = arguments['message'] ?? '';
        debugPrint('[nyx-qjs][$instanceId][$level] $message');
        return null;

      case 'timer.start':
        final id = arguments['id'];
        final delayMs = (arguments['delayMs'] as num?)?.toInt() ?? 0;
        if (id is! int) throw const QuickJsHostError('invalid_parameters');
        _timers.remove(id)?.cancel();
        _timers[id] = Timer(
          Duration(milliseconds: delayMs.clamp(0, 86400000)),
          () {
            _timers.remove(id);
            final runtime = _runtime;
            if (_disposed || runtime == null || runtime.isDisposed) return;
            unawaited(
              runtime
                  .dispatchEvent(<String, Object?>{'kind': 'timer', 'id': id})
                  .catchError((Object _) {}),
            );
          },
        );
        return null;

      case 'timer.cancel':
        final id = arguments['id'];
        if (id is int) {
          _timers.remove(id)?.cancel();
        }
        return null;

      case 'crypto.randomBytes':
        final length = ((arguments['length'] as num?)?.toInt() ?? 4096).clamp(
          1,
          65536,
        );
        return base64Encode(_randomBytes(length));

      case 'crypto.digest':
        final algorithm = (arguments['algorithm'] as String?)?.toUpperCase();
        final dataBase64 = arguments['dataBase64'];
        if (algorithm != 'SHA-256' || dataBase64 is! String) {
          throw const QuickJsHostError('unsupported_algorithm');
        }
        final inputBytes = base64Decode(dataBase64);
        final digest = sha256.convert(inputBytes);
        return base64Encode(digest.bytes);

      case 'bytes.inflate':
        final format = (arguments['format'] as String?)?.trim().toLowerCase();
        final dataBase64 = arguments['dataBase64'];
        if (dataBase64 is! String) {
          throw const QuickJsHostError('invalid_parameters');
        }
        final Uint8List compressed;
        try {
          compressed = base64Decode(dataBase64);
        } on FormatException {
          throw const QuickJsHostError('invalid_parameters', 'invalid_base64');
        }
        final Converter<List<int>, List<int>> decoder;
        switch (format) {
          case 'gzip':
            decoder = GZipCodec().decoder;
            break;
          case 'deflate':
            decoder = ZLibDecoder(raw: false);
            break;
          case 'deflate-raw':
            decoder = ZLibDecoder(raw: true);
            break;
          default:
            throw QuickJsHostError('unsupported_compression_format', format);
        }
        try {
          const maxInflateBytes = 32 * 1024 * 1024;
          final output = BytesBuilder(copy: false);
          final sink = ByteConversionSink.withCallback((_) {});
          final chunked = decoder.startChunkedConversion(
            ChunkedConversionSink<List<int>>.withCallback((chunks) {
              for (final chunk in chunks) {
                if (output.length + chunk.length > maxInflateBytes) {
                  throw const QuickJsHostError('response_too_large');
                }
                output.add(chunk);
              }
            }),
          );
          chunked.add(compressed);
          chunked.close();
          sink.close();
          return base64Encode(output.takeBytes());
        } on QuickJsHostError {
          rethrow;
        } catch (error) {
          throw QuickJsHostError('decompression_failed', error.toString());
        }

      case 'runtime.sdkReady':
        _sdkReady = true;
        unawaited(_flushPendingSdkEvents());
        return null;

      case 'runtime.ready':
        if (!_activationCompleter.isCompleted) {
          _activationCompleter.complete();
        }
        return null;

      case 'runtime.failed':
        final message = (arguments['message'] as String?) ?? 'plugin_failed';
        debugPrint('[nyx-qjs] plugin=$instanceId runtime.failed: $message');
        if (!_activationCompleter.isCompleted) {
          _activationCompleter.completeError(QuickJsEvalException(message));
        } else if (!_disposed && isCurrent()) {
          onFailed('plugin_failed');
        }
        return null;

      case 'sdk':
        return _handleSdkInvoke(arguments);

      case 'storage':
        return _handleStorageInvoke(arguments);

      case 'generation':
        return _handleGenerationInvoke(arguments);

      default:
        throw QuickJsHostError('unsupported_operation', operation);
    }
  }

  Future<Object?> _handleSdkInvoke(Map<String, Object?> arguments) async {
    if (!capabilities.contains('sdk.invoke')) {
      throw const QuickJsHostError('stale_or_denied');
    }
    final operation = arguments['operation'];
    final rawArgs = arguments['arguments'];
    final handler = onSdk;
    if (operation is! String ||
        operation.length > 128 ||
        !_sdkOperationPattern.hasMatch(operation) ||
        rawArgs is! Map<Object?, Object?>) {
      throw const QuickJsHostError('invalid_parameters');
    }
    if (handler == null) {
      throw const QuickJsHostError('sdk_unavailable');
    }
    if (_sdkPending >= 64) {
      throw const QuickJsHostError('sdk_busy');
    }
    final sdkArgs = rawArgs.map((k, v) => MapEntry(k.toString(), v));
    _hasInvokedSdk = true;
    _sdkPending++;
    bool current() => !_disposed && isCurrent();
    try {
      final result = await handler(
        operation,
        sdkArgs,
        current,
      ).timeout(const Duration(seconds: 29));
      if (!current()) throw const QuickJsHostError('stale_or_denied');
      final encoded = jsonEncode(result);
      if (encoded.length > maxContextUnits ||
          utf8.encode(encoded).length > maxContextUnits * 4) {
        throw const QuickJsHostError('response_too_large');
      }
      return result;
    } on QuickJsHostError {
      rethrow;
    } on PlatformException catch (error) {
      throw QuickJsHostError(error.code, error.message);
    } on TimeoutException {
      throw const QuickJsHostError('sdk_timeout');
    } on Object {
      throw QuickJsHostError(current() ? 'sdk_unavailable' : 'stale_or_denied');
    } finally {
      if (_sdkPending > 0) _sdkPending--;
    }
  }

  Future<Object?> _handleStorageInvoke(Map<String, Object?> arguments) async {
    if (!capabilities.contains('storage.local')) {
      throw const QuickJsHostError('stale_or_denied');
    }
    final op = arguments['method'];
    final key = arguments['key'];
    final value = arguments['value'];
    if ((op != 'get' && op != 'set') ||
        key is! String ||
        !_storageKeyPattern.hasMatch(key) ||
        (op == 'set' && value is! String)) {
      throw const QuickJsHostError('unsupported_request');
    }
    try {
      final result = await onStorage(
        op as String,
        key,
        op == 'set' ? value as String : null,
        () => !_disposed && isCurrent(),
      );
      if (_disposed || !isCurrent()) {
        throw StateError('invalid result');
      }
      return op == 'get' ? result : null;
    } catch (_) {
      if (_disposed || !isCurrent()) {
        throw const QuickJsHostError('stale_or_denied');
      }
      throw const QuickJsHostError('storage_unavailable');
    }
  }

  Future<Object?> _handleGenerationInvoke(
    Map<String, Object?> arguments,
  ) async {
    if (!capabilities.contains(localPluginGenerationCapability)) {
      throw const QuickJsHostError('stale_or_denied');
    }
    final method = arguments['method'];
    final id = arguments['id'];
    if (id is! int || id <= 0) {
      throw const QuickJsHostError('invalid_parameters');
    }
    if (!_ready) {
      throw const QuickJsHostError('generation_not_ready');
    }
    if (method == 'stopGeneration') {
      if (_generation?.id == id) _generation?.cancel();
      return null;
    }
    final handler = onGeneration;
    if (handler == null || (method != 'generate' && method != 'generateRaw')) {
      throw const QuickJsHostError('generation_unavailable');
    }
    if (_generation != null) {
      throw const QuickJsHostError('generation_busy');
    }
    final PluginGenerationSpec spec;
    try {
      spec = PluginGenerationSpec.decode(
        arguments['config'],
        raw: method == 'generateRaw',
      );
    } on FormatException {
      throw const QuickJsHostError('invalid_parameters');
    }
    final job = _HeadlessGenerationRun(id);
    Future<void>? lastDelta;
    _generation = job;
    bool current() =>
        !_disposed &&
        _ready &&
        isCurrent() &&
        identical(_generation, job) &&
        !job.ended.isCompleted;
    try {
      final text = await Future.any<String>(<Future<String>>[
        handler(spec, current, job.ended.future, (delta) {
          if (!spec.stream || !current()) return;
          final runtime = _runtime;
          if (runtime == null || runtime.isDisposed) return;
          lastDelta = runtime
              .dispatchEvent(<String, Object?>{
                'kind': 'generationDelta',
                'id': id,
                'text': delta,
              })
              .catchError((Object _) {});
        }),
        job.ended.future.then<String>(
          (_) => throw const QuickJsHostError('generation_cancelled'),
        ),
      ]);
      await Future.any<void>(<Future<void>>[
        lastDelta ?? Future<void>.value(),
        job.ended.future.then<void>(
          (_) => throw const QuickJsHostError('generation_cancelled'),
        ),
      ]);
      if (!current()) throw const QuickJsHostError('generation_cancelled');
      return text;
    } on QuickJsHostError {
      rethrow;
    } on PlatformException catch (error) {
      throw QuickJsHostError(error.code, error.message);
    } finally {
      if (identical(_generation, job)) _generation = null;
      job.cancel();
    }
  }

  /// 释放 QuickJS-NG Worker Isolate、定时器与在途生成任务。
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _ready = false;
    _sdkReady = false;
    _pendingSdkEvents.clear();
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    final gen = _generation;
    _generation = null;
    gen?.cancel();
    if (!_activationCompleter.isCompleted) {
      _activationCompleter.completeError(
        const QuickJsEvalException('runtime_disposed'),
      );
    }
    final runtime = _runtime;
    _runtime = null;
    if (runtime != null) {
      await runtime.dispose().catchError((Object _) {});
    }
  }
}

final class _HeadlessGenerationRun {
  _HeadlessGenerationRun(this.id);

  final int id;
  final Completer<void> ended = Completer<void>();

  void cancel() {
    if (!ended.isCompleted) ended.complete();
  }
}
