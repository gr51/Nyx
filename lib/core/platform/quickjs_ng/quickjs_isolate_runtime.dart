// 在独立 Dart Isolate 中托管 QuickJS-NG 无头脚本运行时，通过异步队列桥接宿主调用。
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:isolate';
import 'dart:typed_data';

/// 宿主异步回调处理函数；返回值须可经 jsonEncode 序列化。
typedef QuickJsHostHandler = Future<Object?> Function(
  String operation,
  Map<String, Object?> arguments,
);

/// 宿主调用拒绝时可携带稳定错误码，映射为 JS Error.code。
final class QuickJsHostError implements Exception {
  const QuickJsHostError(this.code, [this.message]);

  final String code;
  final String? message;

  @override
  String toString() => message == null ? code : '$code: $message';
}

/// QuickJS-NG 评估或微任务执行失败异常。
final class QuickJsEvalException implements Exception {
  const QuickJsEvalException(this.message);

  final String message;

  @override
  String toString() => 'QuickJsEvalException: $message';
}

/// 无头插件 QuickJS-NG 运行时配置。
final class QuickJsRuntimeOptions {
  const QuickJsRuntimeOptions({
    this.libraryPath = 'libnyx_qjs.so',
    this.memoryLimitBytes = 192 * 1024 * 1024,
    this.timeoutMs = 30000,
    this.modules = const <String, String>{},
  });

  final String libraryPath;
  final int memoryLimitBytes;
  final int timeoutMs;
  final Map<String, String> modules;
}

/// 面向主 Isolate 的无头 QuickJS-NG 运行时句柄。
final class QuickJsIsolateRuntime {
  QuickJsIsolateRuntime._(
    this._isolate,
    this._workerPort,
    this._hostPort,
    this._onHostInvoke,
  ) {
    _hostSubscription = _hostPort.listen(_handleWorkerMessage);
  }

  final Isolate _isolate;
  final SendPort _workerPort;
  final ReceivePort _hostPort;
  final QuickJsHostHandler? _onHostInvoke;
  late final StreamSubscription<Object?> _hostSubscription;
  final Map<int, Completer<Object?>> _pendingCommands =
      <int, Completer<Object?>>{};
  int _nextCommandId = 0;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  /// 启动独立 Worker Isolate 并初始化 QuickJS-NG 原生运行时与初始 ESM 模块。
  static Future<QuickJsIsolateRuntime> spawn({
    QuickJsRuntimeOptions options = const QuickJsRuntimeOptions(),
    QuickJsHostHandler? onHostInvoke,
  }) async {
    final readyPort = ReceivePort();
    final hostPort = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn<_WorkerBootstrap>(
        _workerEntry,
        _WorkerBootstrap(
          readyPort: readyPort.sendPort,
          hostPort: hostPort.sendPort,
          libraryPath: options.libraryPath,
          memoryLimitBytes: options.memoryLimitBytes,
          timeoutMs: options.timeoutMs,
          modules: Map<String, String>.unmodifiable(options.modules),
        ),
        debugName: 'nyx-quickjs-worker',
      );
      final first = await readyPort.first;
      readyPort.close();
      if (first is String) {
        hostPort.close();
        isolate.kill(priority: Isolate.immediate);
        throw QuickJsEvalException(first);
      }
      final workerPort = first as SendPort;
      return QuickJsIsolateRuntime._(
        isolate,
        workerPort,
        hostPort,
        onHostInvoke,
      );
    } catch (_) {
      readyPort.close();
      hostPort.close();
      isolate?.kill(priority: Isolate.immediate);
      rethrow;
    }
  }

  /// 在首次 import 前注册虚拟路径上的 ESM 模块源码；已导入模块会被 QuickJS 缓存，重载须重建运行时。
  Future<void> registerModule(String path, String source) async {
    await _sendCommand(<String, Object?>{
      'type': 'registerModule',
      'path': path,
      'source': source,
    });
  }

  /// 执行脚本或 ESM 模块，并驱动微任务队列直到当前批次空闲。
  Future<String> eval(
    String code, {
    String filename = '<eval>',
    bool isModule = false,
  }) async {
    final result = await _sendCommand(<String, Object?>{
      'type': 'eval',
      'code': code,
      'filename': filename,
      'isModule': isModule,
    });
    return result as String;
  }

  /// 向运行时内 globalThis.__nyxReceive 投递事件对象并驱动微任务。
  Future<void> dispatchEvent(Map<String, Object?> event) async {
    await _sendCommand(<String, Object?>{
      'type': 'dispatchEvent',
      'eventJson': jsonEncode(event),
    });
  }

  /// 释放原生 QuickJS-NG 上下文并退出 Worker Isolate。
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final pending = _pendingCommands.values.toList();
    _pendingCommands.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(const QuickJsEvalException('runtime_disposed'));
      }
    }
    final ack = ReceivePort();
    try {
      _workerPort.send(<String, Object?>{
        'type': 'dispose',
        'replyPort': ack.sendPort,
      });
      await ack.first.timeout(const Duration(seconds: 2));
    } catch (_) {
      _isolate.kill(priority: Isolate.immediate);
    } finally {
      ack.close();
      await _hostSubscription.cancel();
      _hostPort.close();
    }
  }

  Future<Object?> _sendCommand(Map<String, Object?> message) {
    if (_disposed) {
      return Future<Object?>.error(
        const QuickJsEvalException('runtime_disposed'),
      );
    }
    final id = ++_nextCommandId;
    final completer = Completer<Object?>();
    _pendingCommands[id] = completer;
    _workerPort.send(<String, Object?>{...message, 'commandId': id});
    return completer.future;
  }

  void _handleWorkerMessage(Object? raw) {
    if (raw is! Map<Object?, Object?>) return;
    final type = raw['type'];
    if (type == 'commandResult') {
      final commandId = raw['commandId'] as int?;
      if (commandId == null) return;
      final completer = _pendingCommands.remove(commandId);
      if (completer == null || completer.isCompleted) return;
      if (raw['ok'] == true) {
        completer.complete(raw['value']);
      } else {
        completer.completeError(
          QuickJsEvalException((raw['error'] as String?) ?? 'unknown_error'),
        );
      }
      return;
    }
    if (type == 'hostInvoke') {
      final callId = raw['callId'] as int;
      final operation = raw['operation'] as String;
      final argsJson = raw['argsJson'] as String;
      unawaited(_processHostInvoke(callId, operation, argsJson));
    }
  }

  Future<void> _processHostInvoke(
    int callId,
    String operation,
    String argsJson,
  ) async {
    if (_disposed) return;
    final handler = _onHostInvoke;
    if (handler == null) {
      _workerPort.send(<String, Object?>{
        'type': 'hostReply',
        'callId': callId,
        'ok': false,
        'errorCode': 'host_unavailable',
        'errorMessage': 'No host handler registered',
      });
      return;
    }
    try {
      final decoded = jsonDecode(argsJson);
      final args = decoded is Map<Object?, Object?>
          ? decoded.map((key, value) => MapEntry(key.toString(), value))
          : <String, Object?>{'value': decoded};
      final result = await handler(operation, args);
      if (_disposed) return;
      _workerPort.send(<String, Object?>{
        'type': 'hostReply',
        'callId': callId,
        'ok': true,
        'resultJson': result == null ? '' : jsonEncode(result),
      });
    } on QuickJsHostError catch (error) {
      if (_disposed) return;
      _workerPort.send(<String, Object?>{
        'type': 'hostReply',
        'callId': callId,
        'ok': false,
        'errorCode': error.code,
        'errorMessage': error.message ?? error.code,
      });
    } catch (error) {
      if (_disposed) return;
      _workerPort.send(<String, Object?>{
        'type': 'hostReply',
        'callId': callId,
        'ok': false,
        'errorCode': 'host_error',
        'errorMessage': error.toString(),
      });
    }
  }
}

final class _WorkerBootstrap {
  const _WorkerBootstrap({
    required this.readyPort,
    required this.hostPort,
    required this.libraryPath,
    required this.memoryLimitBytes,
    required this.timeoutMs,
    required this.modules,
  });

  final SendPort readyPort;
  final SendPort hostPort;
  final String libraryPath;
  final int memoryLimitBytes;
  final int timeoutMs;
  final Map<String, String> modules;
}

void _workerEntry(_WorkerBootstrap bootstrap) {
  final _NyxQjsBindings bindings;
  try {
    bindings = _NyxQjsBindings.open(bootstrap.libraryPath);
  } catch (error) {
    bootstrap.readyPort.send('load_library_failed: $error');
    return;
  }

  final handle = bindings.create(
    bootstrap.memoryLimitBytes,
    bootstrap.timeoutMs,
  );
  if (handle == ffi.nullptr) {
    bootstrap.readyPort.send('nyx_qjs_create_failed');
    return;
  }

  for (final entry in bootstrap.modules.entries) {
    final rc = bindings.registerModule(handle, entry.key, entry.value);
    if (rc != 0) {
      bindings.destroy(handle);
      bootstrap.readyPort.send('register_module_failed: ${entry.key}');
      return;
    }
  }

  final commandPort = ReceivePort();
  bootstrap.readyPort.send(commandPort.sendPort);

  void drainHostCalls() {
    while (true) {
      final call = bindings.pollHostCall(handle);
      if (call == null) break;
      bootstrap.hostPort.send(<String, Object?>{
        'type': 'hostInvoke',
        'callId': call.id,
        'operation': call.operation,
        'argsJson': call.argsJson,
      });
    }
  }

  String? pumpJobs() {
    final err = bindings.executePendingJobs(handle, 4096);
    drainHostCalls();
    return err;
  }

  commandPort.listen((Object? raw) {
    if (raw is! Map<Object?, Object?>) return;
    final type = raw['type'];

    if (type == 'dispose') {
      bindings.requestCancel(handle);
      bindings.destroy(handle);
      commandPort.close();
      final replyPort = raw['replyPort'] as SendPort?;
      replyPort?.send(true);
      Isolate.exit();
    }

    if (type == 'hostReply') {
      final callId = raw['callId'] as int;
      if (raw['ok'] == true) {
        bindings.resolveHostCall(
          handle,
          callId,
          (raw['resultJson'] as String?) ?? '',
        );
      } else {
        bindings.rejectHostCall(
          handle,
          callId,
          (raw['errorCode'] as String?) ?? 'host_error',
          (raw['errorMessage'] as String?) ?? 'host_error',
        );
      }
      pumpJobs();
      return;
    }

    final commandId = raw['commandId'] as int;
    if (type == 'registerModule') {
      final rc = bindings.registerModule(
        handle,
        raw['path'] as String,
        raw['source'] as String,
      );
      bootstrap.hostPort.send(<String, Object?>{
        'type': 'commandResult',
        'commandId': commandId,
        'ok': rc == 0,
        if (rc != 0) 'error': 'register_module_failed',
      });
      return;
    }

    if (type == 'eval') {
      final evalResult = bindings.eval(
        handle,
        raw['code'] as String,
        filename: raw['filename'] as String,
        isModule: raw['isModule'] == true,
      );
      if (evalResult.isError) {
        drainHostCalls();
        bootstrap.hostPort.send(<String, Object?>{
          'type': 'commandResult',
          'commandId': commandId,
          'ok': false,
          'error': evalResult.output,
        });
        return;
      }
      final jobError = pumpJobs();
      if (jobError != null) {
        bootstrap.hostPort.send(<String, Object?>{
          'type': 'commandResult',
          'commandId': commandId,
          'ok': false,
          'error': jobError,
        });
        return;
      }
      bootstrap.hostPort.send(<String, Object?>{
        'type': 'commandResult',
        'commandId': commandId,
        'ok': true,
        'value': evalResult.output,
      });
      return;
    }

    if (type == 'dispatchEvent') {
      final dispatchError = bindings.dispatchEvent(
        handle,
        raw['eventJson'] as String,
      );
      if (dispatchError != null) {
        drainHostCalls();
        bootstrap.hostPort.send(<String, Object?>{
          'type': 'commandResult',
          'commandId': commandId,
          'ok': false,
          'error': dispatchError,
        });
        return;
      }
      final jobError = pumpJobs();
      bootstrap.hostPort.send(<String, Object?>{
        'type': 'commandResult',
        'commandId': commandId,
        'ok': jobError == null,
        'error': ?jobError,
      });
    }
  });
}

final class _EvalResult {
  const _EvalResult(this.output, {required this.isError});

  final String output;
  final bool isError;
}

final class _PolledHostCall {
  const _PolledHostCall(this.id, this.operation, this.argsJson);

  final int id;
  final String operation;
  final String argsJson;
}

typedef _CreateNative = ffi.Pointer<ffi.Void> Function(
  ffi.Size memoryLimitBytes,
  ffi.Uint64 timeoutMs,
);
typedef _CreateDart = ffi.Pointer<ffi.Void> Function(
  int memoryLimitBytes,
  int timeoutMs,
);

typedef _RegisterModuleNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void> handle,
  ffi.Pointer<ffi.Uint8> path,
  ffi.Pointer<ffi.Uint8> source,
  ffi.Size sourceLen,
);
typedef _RegisterModuleDart = int Function(
  ffi.Pointer<ffi.Void> handle,
  ffi.Pointer<ffi.Uint8> path,
  ffi.Pointer<ffi.Uint8> source,
  int sourceLen,
);

typedef _EvalNative = ffi.Pointer<ffi.Uint8> Function(
  ffi.Pointer<ffi.Void> handle,
  ffi.Pointer<ffi.Uint8> code,
  ffi.Size codeLen,
  ffi.Pointer<ffi.Uint8> filename,
  ffi.Int32 isModule,
  ffi.Pointer<ffi.Int32> outIsError,
);
typedef _EvalDart = ffi.Pointer<ffi.Uint8> Function(
  ffi.Pointer<ffi.Void> handle,
  ffi.Pointer<ffi.Uint8> code,
  int codeLen,
  ffi.Pointer<ffi.Uint8> filename,
  int isModule,
  ffi.Pointer<ffi.Int32> outIsError,
);

typedef _ExecutePendingJobsNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void> handle,
  ffi.Int32 maxJobs,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outError,
);
typedef _ExecutePendingJobsDart = int Function(
  ffi.Pointer<ffi.Void> handle,
  int maxJobs,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outError,
);

typedef _PollHostCallNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void> handle,
  ffi.Pointer<ffi.Int64> outId,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outOp,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outArgsJson,
);
typedef _PollHostCallDart = int Function(
  ffi.Pointer<ffi.Void> handle,
  ffi.Pointer<ffi.Int64> outId,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outOp,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outArgsJson,
);

typedef _ResolveHostCallNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void> handle,
  ffi.Int64 requestId,
  ffi.Pointer<ffi.Uint8> resultJson,
);
typedef _ResolveHostCallDart = int Function(
  ffi.Pointer<ffi.Void> handle,
  int requestId,
  ffi.Pointer<ffi.Uint8> resultJson,
);

typedef _RejectHostCallNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void> handle,
  ffi.Int64 requestId,
  ffi.Pointer<ffi.Uint8> errorCode,
  ffi.Pointer<ffi.Uint8> errorMessage,
);
typedef _RejectHostCallDart = int Function(
  ffi.Pointer<ffi.Void> handle,
  int requestId,
  ffi.Pointer<ffi.Uint8> errorCode,
  ffi.Pointer<ffi.Uint8> errorMessage,
);

typedef _DispatchEventNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void> handle,
  ffi.Pointer<ffi.Uint8> eventJson,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outError,
);
typedef _DispatchEventDart = int Function(
  ffi.Pointer<ffi.Void> handle,
  ffi.Pointer<ffi.Uint8> eventJson,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outError,
);

typedef _VoidHandleNative = ffi.Void Function(ffi.Pointer<ffi.Void> handle);
typedef _VoidHandleDart = void Function(ffi.Pointer<ffi.Void> handle);

typedef _AllocNative = ffi.Pointer<ffi.Void> Function(ffi.Size size);
typedef _AllocDart = ffi.Pointer<ffi.Void> Function(int size);

typedef _FreeNative = ffi.Void Function(ffi.Pointer<ffi.Void> ptr);
typedef _FreeDart = void Function(ffi.Pointer<ffi.Void> ptr);

typedef _FreeStringNative = ffi.Void Function(ffi.Pointer<ffi.Uint8> ptr);
typedef _FreeStringDart = void Function(ffi.Pointer<ffi.Uint8> ptr);

final class _NyxQjsBindings {
  _NyxQjsBindings._(ffi.DynamicLibrary lib)
      : _create = lib.lookupFunction<_CreateNative, _CreateDart>(
          'nyx_qjs_create',
        ),
        _registerModule =
            lib.lookupFunction<_RegisterModuleNative, _RegisterModuleDart>(
          'nyx_qjs_register_module',
        ),
        _eval = lib.lookupFunction<_EvalNative, _EvalDart>('nyx_qjs_eval'),
        _executePendingJobs = lib.lookupFunction<_ExecutePendingJobsNative,
            _ExecutePendingJobsDart>('nyx_qjs_execute_pending_jobs'),
        _pollHostCall =
            lib.lookupFunction<_PollHostCallNative, _PollHostCallDart>(
          'nyx_qjs_poll_host_call',
        ),
        _resolveHostCall =
            lib.lookupFunction<_ResolveHostCallNative, _ResolveHostCallDart>(
          'nyx_qjs_resolve_host_call',
        ),
        _rejectHostCall =
            lib.lookupFunction<_RejectHostCallNative, _RejectHostCallDart>(
          'nyx_qjs_reject_host_call',
        ),
        _dispatchEvent =
            lib.lookupFunction<_DispatchEventNative, _DispatchEventDart>(
          'nyx_qjs_dispatch_event',
        ),
        _requestCancel =
            lib.lookupFunction<_VoidHandleNative, _VoidHandleDart>(
          'nyx_qjs_request_cancel',
        ),
        _destroy = lib.lookupFunction<_VoidHandleNative, _VoidHandleDart>(
          'nyx_qjs_destroy',
        ),
        _alloc = lib.lookupFunction<_AllocNative, _AllocDart>('nyx_qjs_alloc'),
        _free = lib.lookupFunction<_FreeNative, _FreeDart>('nyx_qjs_free'),
        _freeString = lib.lookupFunction<_FreeStringNative, _FreeStringDart>(
          'nyx_qjs_free_string',
        );

  factory _NyxQjsBindings.open(String libraryPath) =>
      _NyxQjsBindings._(ffi.DynamicLibrary.open(libraryPath));

  final _CreateDart _create;
  final _RegisterModuleDart _registerModule;
  final _EvalDart _eval;
  final _ExecutePendingJobsDart _executePendingJobs;
  final _PollHostCallDart _pollHostCall;
  final _ResolveHostCallDart _resolveHostCall;
  final _RejectHostCallDart _rejectHostCall;
  final _DispatchEventDart _dispatchEvent;
  final _VoidHandleDart _requestCancel;
  final _VoidHandleDart _destroy;
  final _AllocDart _alloc;
  final _FreeDart _free;
  final _FreeStringDart _freeString;

  ffi.Pointer<ffi.Void> create(int memoryLimitBytes, int timeoutMs) =>
      _create(memoryLimitBytes, timeoutMs);

  void requestCancel(ffi.Pointer<ffi.Void> handle) => _requestCancel(handle);

  void destroy(ffi.Pointer<ffi.Void> handle) => _destroy(handle);

  int registerModule(
    ffi.Pointer<ffi.Void> handle,
    String path,
    String source,
  ) {
    final pathBuf = _toCString(path);
    final sourceBytes = utf8.encode(source);
    final sourceBuf = _toCBytes(sourceBytes);
    try {
      return _registerModule(handle, pathBuf, sourceBuf, sourceBytes.length);
    } finally {
      _free(pathBuf.cast<ffi.Void>());
      _free(sourceBuf.cast<ffi.Void>());
    }
  }

  _EvalResult eval(
    ffi.Pointer<ffi.Void> handle,
    String code, {
    required String filename,
    required bool isModule,
  }) {
    final codeBytes = utf8.encode(code);
    final codeBuf = _toCBytes(codeBytes);
    final filenameBuf = _toCString(filename);
    final outIsError = _alloc(ffi.sizeOf<ffi.Int32>()).cast<ffi.Int32>();
    outIsError.value = 0;
    try {
      final rawOut = _eval(
        handle,
        codeBuf,
        codeBytes.length,
        filenameBuf,
        isModule ? 1 : 0,
        outIsError,
      );
      final isError = outIsError.value != 0;
      if (rawOut == ffi.nullptr) {
        return _EvalResult('', isError: isError);
      }
      try {
        return _EvalResult(_fromCString(rawOut), isError: isError);
      } finally {
        _freeString(rawOut);
      }
    } finally {
      _free(codeBuf.cast<ffi.Void>());
      _free(filenameBuf.cast<ffi.Void>());
      _free(outIsError.cast<ffi.Void>());
    }
  }

  String? executePendingJobs(ffi.Pointer<ffi.Void> handle, int maxJobs) {
    final outError = _alloc(
      ffi.sizeOf<ffi.Pointer<ffi.Uint8>>(),
    ).cast<ffi.Pointer<ffi.Uint8>>();
    outError.value = ffi.nullptr;
    try {
      final status = _executePendingJobs(handle, maxJobs, outError);
      if (status < 0) {
        final errPtr = outError.value;
        if (errPtr == ffi.nullptr) return 'pending_job_failed';
        try {
          return _fromCString(errPtr);
        } finally {
          _freeString(errPtr);
        }
      }
      return null;
    } finally {
      _free(outError.cast<ffi.Void>());
    }
  }

  _PolledHostCall? pollHostCall(ffi.Pointer<ffi.Void> handle) {
    final outId = _alloc(ffi.sizeOf<ffi.Int64>()).cast<ffi.Int64>();
    final outOp = _alloc(
      ffi.sizeOf<ffi.Pointer<ffi.Uint8>>(),
    ).cast<ffi.Pointer<ffi.Uint8>>();
    final outArgs = _alloc(
      ffi.sizeOf<ffi.Pointer<ffi.Uint8>>(),
    ).cast<ffi.Pointer<ffi.Uint8>>();
    outOp.value = ffi.nullptr;
    outArgs.value = ffi.nullptr;
    try {
      final rc = _pollHostCall(handle, outId, outOp, outArgs);
      if (rc != 1) return null;
      final id = outId.value;
      final opPtr = outOp.value;
      final argsPtr = outArgs.value;
      try {
        return _PolledHostCall(
          id,
          opPtr == ffi.nullptr ? '' : _fromCString(opPtr),
          argsPtr == ffi.nullptr ? '{}' : _fromCString(argsPtr),
        );
      } finally {
        if (opPtr != ffi.nullptr) _freeString(opPtr);
        if (argsPtr != ffi.nullptr) _freeString(argsPtr);
      }
    } finally {
      _free(outId.cast<ffi.Void>());
      _free(outOp.cast<ffi.Void>());
      _free(outArgs.cast<ffi.Void>());
    }
  }

  int resolveHostCall(
    ffi.Pointer<ffi.Void> handle,
    int requestId,
    String resultJson,
  ) {
    if (resultJson.isEmpty) {
      return _resolveHostCall(handle, requestId, ffi.nullptr);
    }
    final buf = _toCString(resultJson);
    try {
      return _resolveHostCall(handle, requestId, buf);
    } finally {
      _free(buf.cast<ffi.Void>());
    }
  }

  int rejectHostCall(
    ffi.Pointer<ffi.Void> handle,
    int requestId,
    String errorCode,
    String errorMessage,
  ) {
    final codeBuf = _toCString(errorCode);
    final msgBuf = _toCString(errorMessage);
    try {
      return _rejectHostCall(handle, requestId, codeBuf, msgBuf);
    } finally {
      _free(codeBuf.cast<ffi.Void>());
      _free(msgBuf.cast<ffi.Void>());
    }
  }

  String? dispatchEvent(ffi.Pointer<ffi.Void> handle, String eventJson) {
    final jsonBuf = _toCString(eventJson);
    final outError = _alloc(
      ffi.sizeOf<ffi.Pointer<ffi.Uint8>>(),
    ).cast<ffi.Pointer<ffi.Uint8>>();
    outError.value = ffi.nullptr;
    try {
      final rc = _dispatchEvent(handle, jsonBuf, outError);
      if (rc != 0) {
        final errPtr = outError.value;
        if (errPtr == ffi.nullptr) return 'dispatch_event_failed';
        try {
          return _fromCString(errPtr);
        } finally {
          _freeString(errPtr);
        }
      }
      return null;
    } finally {
      _free(jsonBuf.cast<ffi.Void>());
      _free(outError.cast<ffi.Void>());
    }
  }

  ffi.Pointer<ffi.Uint8> _toCString(String value) =>
      _toCBytes(utf8.encode(value));

  ffi.Pointer<ffi.Uint8> _toCBytes(List<int> bytes) {
    final ptr = _alloc(bytes.length + 1).cast<ffi.Uint8>();
    final view = ptr.asTypedList(bytes.length + 1);
    view.setAll(0, bytes);
    view[bytes.length] = 0;
    return ptr;
  }

  String _fromCString(ffi.Pointer<ffi.Uint8> ptr) {
    var length = 0;
    while (ptr[length] != 0) {
      length++;
    }
    if (length == 0) return '';
    return utf8.decode(Uint8List.fromList(ptr.asTypedList(length)));
  }
}
