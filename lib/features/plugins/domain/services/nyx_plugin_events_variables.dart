// 定义 Nyx 原生插件的事件订阅门面、变量作用域门面与串行变更队列。
part of 'nyx_plugin_sdk.dart';

final class NyxPluginEvents {
  NyxPluginEvents._(this._host, this._bus);

  final NyxPluginHostContext _host;
  final NyxEventBus _bus;
  final _subscriptions = <void Function()>{};

  Stream<NyxEventRecord> subscribe(String topic, {int? fromCursor}) {
    _host._require('events.subscribe');
    late final StreamController<NyxEventRecord> controller;
    StreamSubscription<NyxEventRecord>? subscription;

    void stop() {
      _subscriptions.remove(stop);
      final current = subscription;
      subscription = null;
      if (current != null) unawaited(current.cancel());
      if (!controller.isClosed) unawaited(controller.close());
    }

    controller = StreamController<NyxEventRecord>(
      onListen: () {
        _subscriptions.add(stop);
        void connect() {
          if (controller.isClosed || !_host._access.isCurrent) {
            stop();
            return;
          }
          subscription = _bus
              .subscribe(
                topic,
                fromCursor: fromCursor,
                sessionId: _host.sessionId,
              )
              .listen(
                controller.add,
                onError: controller.addError,
                onDone: stop,
              );
          if (controller.isPaused) subscription!.pause();
        }

        if (_host._access._active) {
          connect();
        } else {
          unawaited(
            _host._access._started.future.then((started) {
              if (started) {
                connect();
              } else {
                stop();
              }
            }),
          );
        }
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: stop,
    );
    return controller.stream.where((_) => _host._access.isCurrent);
  }

  NyxEventRecord publish(
    String topic, [
    Map<String, Object?> payload = const {},
  ]) {
    _host._requireActive();
    _host._require('events.publish');
    if (!RegExp(r'^[a-zA-Z0-9_.-]{1,128}$').hasMatch(topic)) {
      throw ArgumentError.value(topic, 'topic');
    }
    return _bus.publish(
      'plugin.${_host.pluginId}.$topic',
      _host.sessionId,
      VariableValues(payload).entries,
    );
  }

  void _revoke() {
    for (final stop in _subscriptions.toList()) {
      stop();
    }
  }
}

enum NyxVariableScope { global, character, chat, message, swipe }

/// 旧宿主保留 SDK 写队列；原子宿主自行发布，只在同步变换期间拒绝重入。
final _variableQueues = Expando<_SdkVariableQueue>();
final _chatQueues = Expando<_SdkMutationQueue>();
final _resourceQueues = Expando<_SdkMutationQueue>();

final class _SdkMutationQueue {
  Future<void> _tail = Future.value();
  Future<T> run<T>(Future<T> Function() operation) {
    final prior = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return () async {
      try {
        await prior;
        return await operation();
      } finally {
        done.complete();
      }
    }();
  }
}

/// Zone 标记只在本次操作完成前有效，延后触发的回调仍可正常排队。
final class _SdkVariableQueue {
  final _queue = _SdkMutationQueue();
  bool _transforming = false;

  void _checkTransform() {
    if (_transforming) {
      throw StateError('变量变换回调不可重入同一宿主的变量 API');
    }
  }

  T transform<T>(T Function() operation) {
    _checkTransform();
    _transforming = true;
    try {
      return operation();
    } finally {
      _transforming = false;
    }
  }

  /// 原子宿主仍按宿主顺序串行提交；同步变换回调内的 SDK 再入会立即拒绝，
  /// 不会等待当前保存完成后再自等。
  Future<T> runAtomic<T>(Future<T> Function() operation) => run(operation);

  Future<T> run<T>(Future<T> Function() operation) {
    _checkTransform();
    final running = Zone.current[this];
    if (running is _VariableQueueTurn && running.active) {
      throw StateError('变量操作不可在同一宿主的变量回调内重入');
    }
    return _queue.run(() async {
      final turn = _VariableQueueTurn();
      try {
        return await runZoned<Future<T>>(operation, zoneValues: {this: turn});
      } finally {
        turn.active = false;
      }
    });
  }
}

final class _VariableQueueTurn {
  bool active = true;
}

final class NyxPluginVariables {
  NyxPluginVariables._(this._access, this._ports);
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  _SdkVariableQueue get _queue =>
      _variableQueues[_ports] ??= _SdkVariableQueue();

  /// 与 readScope(chat) 一样读取存储值，不把 变量投影当成可写基础值。
  Future<Object?> read(String key) {
    VariableValues.checkKey(key);
    return _run('variables.read', () async {
      final ports = _ports;
      final value = ports is NyxPluginScopedVariablePorts
          ? (await (ports as NyxPluginScopedVariablePorts).readScope(
              _access,
              NyxVariableScope.chat,
            ))[key]
          : await ports.readVariable(_access, key);
      return _copyValue(value);
    });
  }

  /// null 是单键值；删除键使用 patchScope(chat, {key: null})。
  Future<void> write(String key, Object? value) {
    VariableValues.checkKey(key);
    final snapshot = _copyValue(value);
    return _run(
      'variables.write',
      () => _ports.writeVariable(_access, key, snapshot),
      write: true,
    );
  }

  NyxPluginScopedVariablePorts get _scoped =>
      _ports is NyxPluginScopedVariablePorts
      ? _ports as NyxPluginScopedVariablePorts
      : throw UnsupportedError('宿主尚未提供多作用域变量能力');

  Future<Map<String, Object?>> readScope(NyxVariableScope scope) => _run(
    'variables.read',
    () async => _copyMap(await _scoped.readScope(_access, scope)),
  );

  Future<void> replaceScope(
    NyxVariableScope scope,
    Map<String, Object?> values,
  ) => _guarded(() {
    _requirePermission('variables.write');
    final snapshot = _copyMap(values);
    return _mutateScope(scope, (_) => snapshot, readCurrent: false);
  });

  /// 顶层 null 表示删除该键；其余值按 JSON 数据深拷贝后写入。
  Future<void> patchScope(NyxVariableScope scope, Map<String, Object?> patch) =>
      _guarded(() {
        _requirePermission('variables.write');
        final snapshot = _copyMap(patch);
        return _mutateScope(scope, (current) {
          for (final entry in snapshot.entries) {
            if (entry.value == null) {
              current.remove(entry.key);
            } else {
              current[entry.key] = entry.value;
            }
          }
          return current;
        });
      });

  /// 回调仅同步变换传入的可变副本，不得重入同一宿主的变量 API。
  /// 同宿主 SDK 调用按顺序完成；chat 的同步提交由可选原子端口提供。
  Future<void> updateVariablesWith(
    NyxVariableScope scope,
    Map<String, Object?> Function(Map<String, Object?> current) update,
  ) => _guarded(
    () => _mutateScope(
      scope,
      (current) => _copyMap(update(_mutableMap(current))),
    ),
  );

  /// 回调在队列外执行；读取时固定 owner，提交时校验取消、租约与版本。
  Future<Map<String, Object?>> readMessage(
    String messageId, {
    int? swipeIndex,
  }) async {
    _requirePermission('variables.read');
    NyxPluginChat._checkId(messageId);
    if (swipeIndex != null) {
      RangeError.checkValueInInterval(swipeIndex, 0, 63, 'swipeIndex');
    }
    final ports = _ports;
    if (ports is! NyxPluginMessageVariablePorts) {
      throw UnsupportedError('宿主尚未提供消息变量能力');
    }
    final messagePorts = ports as NyxPluginMessageVariablePorts;
    return _run(
      'variables.read',
      () => messagePorts
          .readMessageVariables(_access, messageId, swipeIndex: swipeIndex)
          .then(_copyMap),
    );
  }

  Future<void> replaceMessage(
    String messageId,
    Map<String, Object?> values, {
    int? swipeIndex,
  }) async {
    _requirePermission('variables.write');
    _requireActiveAccess(_access);
    NyxPluginChat._checkId(messageId);
    if (swipeIndex != null) {
      RangeError.checkValueInInterval(swipeIndex, 0, 63, 'swipeIndex');
    }
    final ports = _ports;
    if (ports is! NyxPluginMessageVariablePorts) {
      throw UnsupportedError('宿主尚未提供消息变量能力');
    }
    final snapshot = _copyMap(values);
    final messagePorts = ports as NyxPluginMessageVariablePorts;
    await _run(
      'variables.write',
      () => messagePorts.replaceMessageVariables(
        _access,
        messageId,
        snapshot,
        swipeIndex: swipeIndex,
      ),
      write: true,
    );
  }

  Future<void> updateVariablesAsync(
    NyxVariableScope scope,
    Future<Map<String, Object?>> Function(Map<String, Object?> current)
    update, {
    void Function()? checkCurrent,
  }) => _guarded(() async {
    void check() {
      _requirePermission('variables.write');
      _requirePermission('variables.read');
      _requireActiveAccess(_access);
      checkCurrent?.call();
    }

    check();
    final ports = _ports;
    if (ports is! NyxPluginVariableTransactionPorts) {
      throw UnsupportedError('宿主尚未提供固定作用域的异步变量事务');
    }
    final transaction = await _queue.run(
      () => _access._call(() async {
        check();
        final snapshot = await (ports as NyxPluginVariableTransactionPorts)
            .captureVariableTransaction(_access, scope);
        check();
        return snapshot;
      }),
    );
    // 脚本可以在回调中重入 readScope；不能持有它等待的变量队列。
    final next = _copyMap(await update(_mutableMap(transaction.values)));
    check();
    await _queue.run(
      () => _access._call(() async {
        check();
        await transaction.commit(next, checkCurrent: check);
      }),
    );
  });

  Future<void> _mutateScope(
    NyxVariableScope scope,
    Map<String, Object?> Function(Map<String, Object?>) mutate, {
    bool readCurrent = true,
  }) {
    void requireAccess() {
      _requirePermission('variables.write');
      if (readCurrent) _requirePermission('variables.read');
      _requireActiveAccess(_access);
    }

    requireAccess();
    final queue = _queue;
    Future<void> operation() async {
      requireAccess();
      await _access._call(() async {
        Map<String, Object?> transform(Map<String, Object?> current) =>
            queue.transform(() {
              requireAccess();
              final next = _copyMap(mutate(_copyMap(current)));
              requireAccess();
              return next;
            });

        final ports = _ports;
        if (readCurrent &&
            scope == NyxVariableScope.chat &&
            ports is NyxPluginChatVariableMutationPort) {
          await (ports as NyxPluginChatVariableMutationPort)
              .mutateChatVariables(_access, transform);
          return;
        }
        if (readCurrent && ports is NyxPluginScopedVariableMutationPort) {
          await (ports as NyxPluginScopedVariableMutationPort)
              .mutateScopeVariables(_access, scope, transform);
          return;
        }
        final scoped = _scoped;
        final current = readCurrent
            ? await scoped.readScope(_access, scope)
            : <String, Object?>{};
        await scoped.replaceScope(_access, scope, transform(current));
      });
    }

    // Queue whole RMW transactions, but keep the callback itself synchronous and
    // reject re-entry before enqueueing; persistence holds no transformation lock.
    return queue.run(operation);
  }

  /// 入口校验与输入复制的错误统一经返回的 Future 交付。
  static Future<T> _guarded<T>(Future<T> Function() start) {
    try {
      return start();
    } on Object catch (error, stackTrace) {
      return Future<T>.error(error, stackTrace);
    }
  }

  Future<T> _run<T>(
    String permission,
    Future<T> Function() operation, {
    bool write = false,
  }) => _guarded(() => _runChecked(permission, operation, write: write));

  Future<T> _runChecked<T>(
    String permission,
    Future<T> Function() operation, {
    bool write = false,
  }) {
    void requireAccess() {
      _requirePermission(permission);
      if (write) _requireActiveAccess(_access);
    }

    requireAccess();
    final queue = _queue;
    Future<T> call() {
      requireAccess();
      return _access._call(operation);
    }

    if (write) return queue.run(call);
    return _ports is NyxPluginChatVariableMutationPort ||
            _ports is NyxPluginScopedVariableMutationPort
        ? queue.runAtomic(call)
        : queue.run(call);
  }

  void _requirePermission(String id) {
    _access._check();
  }
}

