// 将脚本 JSON 调用桥接到会话 SDK，管理文档租约、异步任务、订阅及回调。
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:nyx/core/diagnostics/nyx_perf_trace.dart';
import 'package:flutter/services.dart';

import 'package:nyx/core/platform/bounded_raster_image.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_script_lease.dart'
    show compatibilityScriptErrorCodes;
import 'package:nyx/features/chat_resources/data/services/bounded_resource_json.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/data/services/nyx_character_import.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_avatar_repository.dart';
import 'package:nyx/features/stories/data/services/chat_import_draft_codec.dart';
import 'package:nyx/features/tables/domain/models/table_batch.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/data/services/nyx_declarative_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_file_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

part 'nyx_plugin_script_bridge_bytes.dart';
part 'nyx_plugin_script_bridge_data.dart';
part 'nyx_plugin_script_bridge_extensions.dart';
part 'nyx_plugin_script_bridge_peers.dart';
part 'nyx_plugin_script_bridge_utilities.dart';
part 'nyx_plugin_script_bridge_resources.dart';
part 'nyx_plugin_script_bridge_tools.dart';
part 'nyx_plugin_script_bridge_conversation.dart';
part 'nyx_plugin_script_bridge_shared_documents.dart';
part 'nyx_plugin_script_bridge_imports.dart';

/// 每个脚本文档持有独立桥；dispose 不负责撤销调用方拥有的宿主。
final class NyxPluginScriptBridge {
  NyxPluginScriptBridge({
    required NyxPluginHostContext host,
    required this._publishEvent,
    bool Function()? isCurrent,
  }) : _host = host,
       _documentIsCurrent = isCurrent {
    unawaited(host.revoked.then((_) => dispose()));
  }

  final NyxPluginHostContext _host;
  final Future<bool> Function(Map<String, Object?>) _publishEvent;
  final bool Function()? _documentIsCurrent;
  final _calls = <Completer<Object?>>{};
  final _callbacks = <String>{};
  final _callbackCalls = <String, _ScriptCallbackCall>{};
  final _registrations = <String, List<String>>{};
  final _registrationVersions = <String, int>{};
  final _bytes = _ScriptByteTransfers();
  final _subscriptions = <String, StreamSubscription<Object?>>{};
  final _tasks = <String, _ScriptTask>{};
  final _taskStartedAt = <String, ({int startedAt, String target})>{};
  final _interactionCancellation = NyxPluginCancellationToken();
  bool _disposed = false;
  int _sequence = 0;

  bool get _current =>
      !_disposed && _host.isCurrent && (_documentIsCurrent?.call() ?? true);
  void _check() {
    if (!_current) throw _failure('stale_context');
    (Zone.current[_scriptTaskZone] as _ScriptTask?)?.check();
  }

  /// 所有输入和成功结果均为 JSON；长操作传 taskId 后以 task.complete 完成。
  Future<Object?> invoke(
    String operation,
    Map<String, Object?> arguments,
  ) async {
    final perfLabel = switch (operation) {
      'bytes.open' => 'bridge.bytes.open.${arguments['length']}',
      'bytes.read' => 'bridge.bytes.read',
      'bytes.write' => 'bridge.bytes.write',
      'tasks.start' => 'bridge.task.start.${arguments['operation']}',
      'tasks.complete' => 'bridge.task.complete',
      'callbacks.complete' => 'bridge.callback.complete',
      _ => 'bridge.$operation',
    };
    final perfWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
    final perfFields = <String, Object?>{
      if (arguments['length'] != null) 'length': arguments['length'],
      if (operation == 'callbacks.complete') 'callbackId': arguments['id'],
      if (operation == 'tasks.start') 'taskId': arguments['id'],
      if (arguments['operation'] != null) 'target': arguments['operation'],
      if (arguments['phase'] != null) 'phase': arguments['phase'],
    };
    Completer<Object?>? call;
    try {
      _check();
      final args = _json(arguments, input: true) as Map<String, Object?>;
      // 控制消息必须能在普通请求占满配额时完成回调和取消任务。
      if (operation == 'callbacks.complete') return _completeCallback(args);
      if (operation == 'bytes.open') {
        if (kDebugMode)
          debugPrint('NyxImportTrace bytes.open length=${args['length']}');
      }
      if (operation.startsWith('bytes.')) {
        final result = _json(_bytes.dispatch(operation, args));
        if (operation == 'bytes.read' && result is Map<String, Object?>) {
          final data = result['data'];
          if (data is String) perfFields['base64Characters'] = data.length;
          perfFields['offset'] = result['offset'];
          perfFields['done'] = result['done'];
        }
        return result;
      }
      if (operation == 'tasks.cancel' || operation == 'generation.stop') {
        final result = _cancelTask(_string(args, 'id'));
        _check();
        return result;
      }
      final leaseId = _nullableString(args, 'callbackLeaseId');
      final lease = leaseId == null ? null : _callbackCalls[leaseId];
      if (kDebugMode && (operation == 'tasks.start' || leaseId != null)) {
        if (kDebugMode) {
          debugPrint(
            'NyxImportTrace invoke op=$operation id=${args['id']} '
            'target=${args['operation']} lease=$leaseId '
            'present=${leaseId != null && _callbackCalls.containsKey(leaseId)}',
          );
        }
      }
      bool current() {
        final bridge = _current;
        final present =
            leaseId == null ||
            (lease != null && _callbackCalls.containsKey(leaseId));
        final same = lease == null || identical(_callbackCalls[leaseId], lease);
        final leased =
            leaseId == null ||
            (same && lease!.isRequestCurrent?.call() == true);
        final ok = bridge && present && same && leased;
        if (!ok && kDebugMode) {
          final trace = StackTrace.current
              .toString()
              .split('\n')
              .take(7)
              .join(' | ');
          if (kDebugMode) {
            debugPrint(
              'NyxImportTrace current false bridge=${identityHashCode(this)} '
              'op=$operation id=${args['id']} target=${args['operation']} '
              'lease=$leaseId '
              'bridgeCurrent=$bridge '
              'present=$present same=$same leased=$leased '
              'host=${_host.isCurrent} doc=${_documentIsCurrent?.call()} '
              'trace=$trace',
            );
          }
        }
        return ok;
      }

      if (!current()) throw _failure('stale_context');
      args.remove('callbackLeaseId');
      call = Completer<Object?>();
      _calls.add(call);
      final active = call;
      unawaited(
        Future<Object?>.sync(
          () => _host.runWithRequestCurrent(
            current,
            () => _dispatch(operation, _map(_bytes.resolve(args))),
          ),
        ).then(
          (value) {
            if (active.isCompleted) return;
            try {
              _check();
              if (!current()) throw _failure('stale_context');
              active.complete(_json(value));
            } on Object catch (error) {
              active.completeError(_sanitize(error));
            }
          },
          onError: (Object error, StackTrace _) {
            if (!active.isCompleted) {
              active.completeError(
                current() ? _sanitize(error) : _failure('stale_context'),
              );
            }
          },
        ),
      );
      return await call.future;
    } on Object catch (error) {
      throw _sanitize(error);
    } finally {
      if (perfWatch != null) {
        nyxPerfTrace('$perfLabel.done', {
          'ms': perfWatch.elapsedMilliseconds,
          ...perfFields,
        });
      }
      if (call != null) _calls.remove(call);
    }
  }

  Future<Object?> _dispatch(String operation, Map<String, Object?> args) async {
    _check();
    switch (operation) {
      case 'tasks.start':
        final target = _string(args, 'operation');
        if (target.startsWith('tasks.') || target == 'callbacks.complete') {
          throw _failure('invalid_arguments');
        }
        return _longOperation(
          {'taskId': _string(args, 'id')},
          () => _dispatch(target, _optionalMap(args, 'arguments')),
          label: target,
        );
      case 'host.info':
        return {
          'abiVersion': NyxPluginHostContext.abiVersion,
          'pluginId': _host.pluginId,
          'digest': _host.release.digest,
          'sessionId': _host.sessionId,
          'manifest': _host.release.manifest.toJson(),
          'capabilities': _host.capabilities,
        };
      case 'events.subscribe':
      case 'events.on':
        return _subscribe(args, settings: false);
      case 'settings.subscribe':
        return _subscribe(args, settings: true);
      case 'events.unsubscribe':
      case 'settings.unsubscribe':
        final sub = _subscriptions.remove(_string(args, 'id'));
        await sub?.cancel();
        return sub != null;
      case 'events.publish':
        return _eventJson(
          _host.events.publish(
            _string(args, 'topic'),
            _optionalMap(args, 'payload'),
          ),
        );
      case 'generation.requestRaw':
      case 'generation.requestRawDetailed':
      case 'generation.runTools':
      case 'generation.request':
      case 'generation.streamRaw':
      case 'generation.streamRawDetailed':
        return _generation(operation, args);
      case 'commands.register':
        return _registerCommand(args);
      case 'commands.unregister':
        final name = _string(args, 'name');
        if (!_matchesRegistration('command/$name', args)) return false;
        final removed = _host.commands.unregister(name);
        _releaseRegistration('command/$name');
        return removed;
      case 'commands.registered':
        return {
          for (final c in _host.commands.registered.values)
            c.name: {
              'name': c.name,
              'description': c.description,
              'parameters': c.parameters,
            },
        };
      case 'commands.run':
        return _longOperation(args, () async {
          await _host.commands.run(
            _string(args, 'name'),
            _optionalMap(args, 'arguments'),
          );
          return null;
        });
      case 'ui.popup':
        return _longOperation(args, () async {
          final result = await _host.ui.popup(
            PluginPopupRequest.fromJson(args),
            cancellationToken:
                (Zone.current[_scriptTaskZone] as _ScriptTask?)?.cancellation ??
                _interactionCancellation,
          );
          _check();
          return result.toJson();
        });
      case 'ui.notify':
        return _host.ui.notify(
          PluginNoticeRequest.fromJson(args),
          cancellationToken: _interactionCancellation,
        );
      case 'ui.clearNotices':
        await _host.ui.clearNotices(id: _nullableString(args, 'id'));
        return null;
      case 'ui.register':
        return _registerUi(args);
      case 'ui.unregister':
        final id = _string(args, 'id');
        if (!_matchesRegistration('ui/$id', args)) return false;
        _host.ui.unregister(id);
        _releaseRegistration('ui/$id');
        return null;
      case 'ui.showOverlay':
        return _host.ui.showOverlay(_string(args, 'id'));
      case 'ui.dismissOverlay':
        return _host.ui.dismissOverlay(_nullableString(args, 'id'));
      case 'stage.set':
        return _setStage(args);
      case 'stage.clear':
        return _host.ui.clearStage();
      default:
        if (operation.startsWith('imports.')) {
          return _importsOperation(operation, args);
        }
        if (operation == 'display.format' || operation == 'display.refresh') {
          return _displayOperation(operation, args);
        }
        if (operation.startsWith('conversation.')) {
          return _conversationOperation(operation, args);
        }
        if (operation.startsWith('tools.')) {
          return _toolOperation(operation, args);
        }
        if (operation.startsWith('plugins.')) return _peers(operation, args);
        if (operation.startsWith('sharedDocuments.')) {
          return _sharedDocuments(operation, args);
        }
        if (operation.startsWith('records.')) return _records(operation, args);
        if (operation.startsWith('macros.')) return _macros(operation, args);
        if (operation.startsWith('extensions.')) {
          return _extension(operation, args);
        }
        if (operation == 'character.read' ||
            operation.startsWith('characters.documents.') ||
            operation.startsWith('resources.') &&
                operation != 'resources.read' &&
                operation != 'resources.requestOverrides') {
          return _resourceOperation(operation, args);
        }
        return _data(operation, args);
    }
  }

  Object _subscribe(Map<String, Object?> args, {required bool settings}) {
    final id = _string(args, 'id');
    if (_subscriptions.containsKey(id)) throw _failure('duplicate_id');
    final Stream<Object?> source = settings
        ? _host.settings.changes
        : _host.events.subscribe(
            _string(args, 'topic'),
            fromCursor: _integer(args, 'fromCursor'),
          );
    late final StreamSubscription<Object?> sub;
    sub = source.listen(
      (value) {
        unawaited(
          _send({
            'type': settings ? 'settings.change' : 'event',
            'id': id,
            if (settings)
              'key': value
            else
              'event': _eventJson(value! as NyxEventRecord),
          }).catchError((Object error) {
            if (identical(_subscriptions[id], sub)) _subscriptions.remove(id);
            unawaited(sub.cancel());
            _sendQuiet({
              'type': 'subscription.error',
              'id': id,
              'error': _errorJson(error),
            });
          }),
        );
      },
      onError: (Object error) {
        _subscriptions.remove(id);
        unawaited(sub.cancel());
        _sendQuiet({
          'type': 'subscription.error',
          'id': id,
          'error': _errorJson(error),
        });
      },
      onDone: () {
        if (identical(_subscriptions[id], sub)) _subscriptions.remove(id);
        _sendQuiet({'type': 'subscription.done', 'id': id});
      },
    );
    _subscriptions[id] = sub;
    return {'id': id};
  }

  Object? _longOperation(
    Map<String, Object?> args,
    Future<Object?> Function() run, {
    void Function()? cancel,
    String label = 'unknown',
  }) {
    final id = _nullableString(args, 'taskId');
    if (id == null) return run();
    final task = _newTask(id, cancel: cancel);
    final taskCall = Zone.current[_scriptTaskZone] as _ScriptTask?;
    if (nyxPerfTraceEnabled && taskCall == null) {
      _taskStartedAt[id] = (
        startedAt: DateTime.now().microsecondsSinceEpoch,
        target: label,
      );
    }
    unawaited(
      Future<Object?>.sync(
        () => runZoned(() {
          _check();
          if (!identical(_tasks[id], task)) throw _failure('cancelled');
          return _host.runWithRequestCurrent(
            () => _current && !task.cancelled,
            run,
          );
        }, zoneValues: {_scriptTaskZone: task}),
      ).then(
        (value) => _finishTask(id, task, value: value),
        onError: (Object error, StackTrace stack) {
          if (kDebugMode) {
            if (kDebugMode) {
              debugPrint(
                'NyxImportTrace task fail id=$id error=$error '
                'stack=${stack.toString().split('\n').take(8).join(' | ')}',
              );
            }
          }
          _finishTask(id, task, error: error);
        },
      ),
    );
    return {'id': id};
  }

  _ScriptTask _newTask(String id, {void Function()? cancel}) {
    _check();
    if (_tasks.containsKey(id)) throw _failure('duplicate_id');
    final task = _ScriptTask(id, cancel);
    _tasks[id] = task;
    return task;
  }

  Future<void> _finishTask(
    String id,
    _ScriptTask task, {
    Object? value,
    Object? error,
  }) async {
    if (!identical(_tasks[id], task)) return;
    _tasks.remove(id);
    final started = _taskStartedAt.remove(id);
    if (started != null) {
      nyxPerfTrace('bridge.task.result.${started.target}', {
        'id': id,
        'ms':
            (DateTime.now().microsecondsSinceEpoch - started.startedAt) ~/ 1000,
        'ok': error == null,
      });
    }
    try {
      await _send({
        'type': 'task.complete',
        'id': id,
        'ok': error == null,
        if (error == null) 'value': value else 'error': _errorJson(error),
      });
    } on Object catch (failure) {
      _sendQuiet({
        'type': 'task.complete',
        'id': id,
        'ok': false,
        'error': _errorJson(failure),
      });
    }
  }

  bool _cancelTask(String id) {
    final task = _tasks.remove(id);
    if (task == null) return false;
    task.cancelled = true;
    task.cancellation.cancel();
    for (final entry in _callbackCalls.entries.toList()) {
      if (!identical(entry.value.task, task)) continue;
      if (kDebugMode) {
        debugPrint(
          'NyxImportTrace callback cancel-task id=${entry.key} task=$id',
        );
      }
      _callbackCalls.remove(entry.key);
      entry.value.timer?.cancel();
      if (!entry.value.result.isCompleted) {
        entry.value.result.completeError(_failure('cancelled'));
      }
      _sendQuiet({'type': 'callback.cancel', 'id': entry.key});
    }
    task.cancel?.call();
    final sub = task.subscription;
    if (sub != null) unawaited(sub.cancel());
    _sendQuiet({
      'type': task.streaming ? 'generation.error' : 'task.complete',
      'id': id,
      'ok': false,
      'error': _errorJson(_failure('cancelled')),
    });
    return true;
  }

  Future<void> _send(
    Map<String, Object?> event, {
    bool Function()? isPending,
  }) async {
    _check();
    final copy = _json(event) as Map<String, Object?>;
    if (isPending?.call() == false) return;
    final delivered = await _publishEvent(copy);
    _check();
    if (!delivered) throw _failure('transport_unavailable');
  }

  void _sendQuiet(Map<String, Object?> event) {
    if (_current) unawaited(_send(event).catchError((Object _) {}));
  }

  void _claimCallback(String id) {
    _check();
    if (_callbacks.contains(id)) throw _failure('duplicate_id');
    _callbacks.add(id);
  }

  Future<Object?> _callback(
    String callbackId,
    Map<String, Object?> arguments, {
    Future<void>? revoked,
    bool Function()? isRequestCurrent,
    bool jsonOnly = false,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    _check();
    if (!_callbacks.contains(callbackId)) throw _failure('callback_revoked');
    final id = 'native-${++_sequence}';
    final callbackWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
    final nestedTask = Zone.current[_scriptTaskZone] as _ScriptTask?;
    final pending = _ScriptCallbackCall(
      callbackId,
      nestedTask,
      jsonOnly: jsonOnly,
      isRequestCurrent: isRequestCurrent,
    );
    _callbackCalls[id] = pending;
    if (kDebugMode) {
      debugPrint(
        'NyxImportTrace callback create bridge=${identityHashCode(this)} id=$id '
        'callbackId=$callbackId revoked=${revoked != null} '
        'scoped=${isRequestCurrent != null} task=${pending.task != null}',
      );
    }
    pending.timer = Timer(timeout, () {
      if (_callbackCalls.remove(id) == pending && !pending.result.isCompleted) {
        if (kDebugMode) debugPrint('NyxImportTrace callback timeout id=$id');
        pending.result.completeError(_failure('callback_timeout'));
        _sendQuiet({'type': 'callback.cancel', 'id': id});
      }
    });
    if (revoked != null) {
      unawaited(
        revoked.then((_) {
          if (!identical(_callbackCalls[id], pending)) return;
          if (kDebugMode) {
            debugPrint(
              'NyxImportTrace callback cancelled id=$id callbackId=$callbackId '
              'done=${pending.result.isCompleted}',
            );
          }
          _callbackCalls.remove(id);
          pending.timer?.cancel();
          if (!pending.result.isCompleted) {
            pending.result.completeError(_failure('cancelled'));
          }
          _sendQuiet({'type': 'callback.cancel', 'id': id});
        }),
      );
    }
    // 不等待发送完成才监听结果；发送挂起仍受回调时限和销毁守卫约束。
    unawaited(
      _send({
        'type': 'callback',
        'id': id,
        'callbackId': callbackId,
        'arguments': arguments,
        if (jsonOnly) 'jsonOnly': true,
        if (isRequestCurrent != null) 'requestScoped': true,
      }, isPending: () => identical(_callbackCalls[id], pending)).catchError((
        Object error,
      ) {
        if (kDebugMode) {
          debugPrint(
            'NyxImportTrace callback send failed bridge=${identityHashCode(this)} '
            'id=$id error=$error',
          );
        }
        if (_callbackCalls.remove(id) == pending &&
            !pending.result.isCompleted) {
          pending.timer?.cancel();
          pending.result.completeError(_sanitize(error));
        }
      }),
    );
    try {
      final value = await pending.result.future;
      _check();
      return value;
    } finally {
      if (callbackWatch != null) {
        nyxPerfTrace('bridge.callback.wait', {
          'ms': callbackWatch.elapsedMilliseconds,
          'id': id,
          'task': nestedTask?.id,
          'phase': arguments['phase'],
          'jsonOnly': jsonOnly,
          if (arguments['phase'] == 'surface')
            'bridgeBytes': (arguments['bridgeScriptBytes'] as List?)?.length,
          if (arguments['phase'] == 'surface')
            'initialBytes': (arguments['initialDataBytes'] as List?)?.length,
          if (arguments['phase'] == 'surface')
            'backgroundScripts':
                (arguments['backgroundScripts'] as List?)?.length,
        });
      }
      pending.timer?.cancel();
      if (_callbackCalls.remove(id) != null) {
        if (kDebugMode)
          debugPrint(
            'NyxImportTrace callback finish bridge=${identityHashCode(this)} id=$id',
          );
      }
    }
  }

  Object? _completeCallback(Map<String, Object?> args) {
    _check();
    final id = _string(args, 'id');
    final ok = _boolean(args, 'ok');
    if (kDebugMode) {
      debugPrint(
        'NyxImportTrace callback complete bridge=${identityHashCode(this)} '
        'id=$id ok=$ok present=${_callbackCalls.containsKey(id)}',
      );
    }
    final pending = _callbackCalls.remove(id);
    if (pending == null) throw _failure('callback_revoked');
    pending.timer?.cancel();
    if (ok) {
      try {
        pending.task?.check();
        final value = args['value'];
        pending.result.complete(
          pending.jsonOnly ? value : _bytes.resolve(value),
        );
      } on Object catch (error) {
        pending.result.completeError(_sanitize(error));
      }
    } else {
      if (kDebugMode)
        debugPrint(
          'NyxImportTrace callback reply id=$id error=${args['error']}',
        );
      // 插件业务错误码属于固定词表时按原身份结束，沙箱层据此执行冲突重试等语义。
      final raw = args['error'];
      final value = raw is Map ? raw['code'] : raw;
      pending.result.completeError(
        value is String && compatibilityScriptErrorCodes.contains(value)
            ? StateError(value)
            : _failure('callback_failed'),
      );
    }
    _check();
    return null;
  }

  bool _matchesRegistration(String key, Map<String, Object?> args) =>
      !args.containsKey('registrationId') ||
      args['registrationId'] == _registrationVersions[key];

  void _releaseRegistration(String key) {
    _registrationVersions.remove(key);
    for (final callback in _registrations.remove(key) ?? const <String>[]) {
      _callbacks.remove(callback);
      for (final entry in _callbackCalls.entries.toList()) {
        if (entry.value.callbackId != callback) continue;
        if (kDebugMode) {
          debugPrint(
            'NyxImportTrace callback release-registration id=${entry.key} '
            'callback=$callback',
          );
        }
        _callbackCalls.remove(entry.key);
        entry.value.timer?.cancel();
        if (!entry.value.result.isCompleted) {
          entry.value.result.completeError(_failure('callback_revoked'));
        }
        _sendQuiet({'type': 'callback.cancel', 'id': entry.key});
      }
    }
  }

  /// 同步结束挂起调用、撤销自身注册和回调；不改变宿主的租约状态。
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _interactionCancellation.cancel();
    final error = _failure('stale_context');
    for (final call in _calls) {
      if (!call.isCompleted) call.completeError(error);
    }
    _calls.clear();
    for (final pending in _callbackCalls.values) {
      pending.timer?.cancel();
      if (!pending.result.isCompleted) pending.result.completeError(error);
    }
    _callbackCalls.clear();
    _callbacks.clear();
    for (final sub in _subscriptions.values) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
    for (final task in _tasks.values) {
      task.cancelled = true;
      task.cancellation.cancel();
      task.cancel?.call();
      final sub = task.subscription;
      if (sub != null) unawaited(sub.cancel());
    }
    _tasks.clear();
    if (_host.isCurrent) {
      for (final key in _registrations.keys.toList()) {
        final slash = key.indexOf('/');
        final kind = key.substring(0, slash), id = key.substring(slash + 1);
        try {
          if (kind == 'command') {
            _host.commands.unregister(id);
          } else if (kind == 'ui') {
            _host.ui.unregister(id);
          } else if (kind == 'macro') {
            _host.macros.unregister(id);
          } else if (kind == 'tool') {
            _host.tools.unregister(
              id,
              registrationId: _registrationVersions[key],
            );
          } else if (kind == 'service') {
            _host.plugins.unregisterService(
              id,
              registrationId: _registrationVersions[key],
            );
          } else {
            _unregisterScriptExtension(kind, id);
          }
        } on Object {
          /* 宿主撤销流程可先于文档清理。 */
        }
      }
    }
    _registrations.clear();
    _registrationVersions.clear();
    _bytes.dispose();
  }
}

final _scriptTaskZone = Object();

final class _ScriptTask {
  _ScriptTask(this.id, this.cancel);
  final String id;
  final void Function()? cancel;
  final cancellation = NyxPluginCancellationToken();
  StreamSubscription<String>? subscription;
  bool streaming = false;
  bool cancelled = false;

  void check() {
    if (cancelled) throw _failure('cancelled');
  }
}

final class _ScriptCallbackCall {
  _ScriptCallbackCall(
    this.callbackId,
    this.task, {
    required this.jsonOnly,
    this.isRequestCurrent,
  });
  final String callbackId;
  final _ScriptTask? task;
  final bool jsonOnly;
  final bool Function()? isRequestCurrent;
  final result = Completer<Object?>();
  Timer? timer;
}

PlatformException _failure(String code) => PlatformException(
  code: code,
  message: switch (code) {
    'stale_context' => '插件上下文已撤销',
    'response_too_large' => '插件回复超过传输上限',
    'invalid_arguments' => '插件调用参数无效',
    'unsupported' => '宿主尚不支持此能力',
    'callback_timeout' => '插件回调超时',
    'cancelled' => '插件操作已取消',
    _ => '插件操作未完成',
  },
);
const _safeCodes = {
  'stale_context',
  'response_too_large',
  'invalid_arguments',
  'unsupported',
  'callback_timeout',
  'cancelled',
  'pending_limit',
  'callback_limit',
  'subscription_limit',
  'duplicate_id',
  'callback_revoked',
  'callback_failed',
  'transport_unavailable',
  'invalid_state',
  'resource_conflict',
  'operation_failed',
  'peer_unavailable',
  'service_unavailable',
  'method_unavailable',
  'service_revoked',
  'peer_failed',
  'rpc_timeout',
  'rpc_limit',
  'rpc_cycle',
  'revision_conflict',
  'tool_denied',
  'tool_unavailable',
  'permission_denied',
  'invalid_tool_call',
  'agent_timeout',
  'agent_history_limit',
};
PlatformException _sanitize(Object error) {
  if (error is PluginFileException) {
    return _failure(switch (error.issue) {
      PluginFileIssue.invalidPath ||
      PluginFileIssue.invalidMetadata => 'invalid_arguments',
      PluginFileIssue.limit => 'response_too_large',
      PluginFileIssue.corrupt => 'invalid_state',
      PluginFileIssue.conflict => 'resource_conflict',
      PluginFileIssue.stale => 'stale_context',
      PluginFileIssue.unavailable => 'operation_failed',
    });
  }
  if (error is ResourceCatalogException) {
    return _failure(switch (error.issue) {
      ResourceCatalogIssue.conflict => 'resource_conflict',
      ResourceCatalogIssue.invalid => 'invalid_arguments',
      ResourceCatalogIssue.tooLarge => 'response_too_large',
      ResourceCatalogIssue.unsupported => 'unsupported',
      ResourceCatalogIssue.corrupt => 'invalid_state',
      ResourceCatalogIssue.load ||
      ResourceCatalogIssue.save => 'operation_failed',
    });
  }
  if (error is InvalidRasterImage) return _failure('invalid_arguments');
  if (error is RasterImageTooLarge) return _failure('response_too_large');
  if (error is PersonaAvatarException) {
    return _failure(switch (error.issue) {
      PersonaAvatarIssue.invalidImage => 'invalid_arguments',
      PersonaAvatarIssue.tooLarge => 'response_too_large',
      PersonaAvatarIssue.unavailable => 'unsupported',
      PersonaAvatarIssue.storage => 'operation_failed',
    });
  }
  if (error is CharacterSaveException) {
    return _failure(switch (error.issue) {
      CharacterSaveIssue.invalidDraft => 'invalid_arguments',
      CharacterSaveIssue.readOnly => 'unsupported',
      CharacterSaveIssue.conflict => 'resource_conflict',
      CharacterSaveIssue.unavailable => 'operation_failed',
    });
  }
  if (error is PluginInteractionCancelled) return _failure('cancelled');
  if (error is NyxPluginRpcException && _safeCodes.contains(error.code)) {
    return _failure(error.code);
  }
  if (error is PlatformException && _safeCodes.contains(error.code)) {
    return _failure(error.code);
  }
  if (error is PluginStateException && error.issue == PluginStateIssue.stale) {
    return _failure('stale_context');
  }
  if (error is UnsupportedError) return _failure('unsupported');
  if (error is ArgumentError ||
      error is FormatException ||
      error is PluginPackageException) {
    return _failure('invalid_arguments');
  }
  if (error is StateError) return _failure('invalid_state');
  return _failure('operation_failed');
}

Map<String, Object?> _errorJson(Object error) {
  final safe = _sanitize(error);
  return {'code': safe.code, 'message': safe.message};
}

Object? _json(Object? value, {bool input = false}) {
  Object? copy(Object? v, int depth) {
    if (depth > 256) {
      throw _failure(input ? 'invalid_arguments' : 'response_too_large');
    }
    if (v == null || v is bool || v is String || v is int) return v;
    if (v is double && v.isFinite) return v;
    if (v is List) return [for (final item in v) copy(item, depth + 1)];
    if (v is Map && v.keys.every((key) => key is String)) {
      return <String, Object?>{
        for (final entry in v.entries)
          entry.key as String: copy(entry.value, depth + 1),
      };
    }
    throw _failure('invalid_arguments');
  }

  return copy(value, 0);
}

Map<String, Object?> _map(Object? v) {
  if (v is! Map<String, Object?>) throw _failure('invalid_arguments');
  return v;
}

Map<String, Object?> _optionalMap(Map<String, Object?> a, String k) =>
    a[k] == null ? <String, Object?>{} : _map(a[k]);
String _string(Map<String, Object?> a, String k) {
  final v = a[k];
  if (v is! String) throw _failure('invalid_arguments');
  return v;
}

String? _nullableString(Map<String, Object?> a, String k) =>
    a[k] == null ? null : _string(a, k);
int? _integer(Map<String, Object?> a, String k) {
  final v = a[k];
  if (v == null) return null;
  if (v is! int) throw _failure('invalid_arguments');
  return v;
}

int? _nullableInteger(Map<String, Object?> a, String k) => _integer(a, k);

bool _boolean(Map<String, Object?> a, String k, [bool? fallback]) {
  final v = a[k] ?? fallback;
  if (v is! bool) throw _failure('invalid_arguments');
  return v;
}

List<Object?> _list(Map<String, Object?> a, String k) {
  final v = a[k];
  if (v is! List<Object?>) throw _failure('invalid_arguments');
  return v;
}

Map<String, Object?> _eventJson(NyxEventRecord e) => {
  'cursor': e.cursor,
  'topic': e.topic,
  'sessionId': e.sessionId,
  'payload': e.payload,
  'timestamp': e.timestamp.toUtc().toIso8601String(),
};
