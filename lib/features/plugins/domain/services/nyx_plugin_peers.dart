// 管理当前会话的插件服务发现、原子发布、调用限额、取消和身份守卫。
part of 'nyx_plugin_sdk.dart';

final _peerInvocationZone = Object();

final class _PeerServiceRegistration {
  _PeerServiceRegistration(this.id, this.service);
  final int id;
  final NyxPluginService service;
  final calls = <NyxPluginCallContext>{};

  void revoke() {
    for (final call in calls.toList()) {
      call._invalidate('service_revoked');
    }
    calls.clear();
  }
}

void _peerName(String value) {
  if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$').hasMatch(value)) {
    throw ArgumentError('插件或服务标识无效');
  }
}

Duration _peerTimeout(Duration timeout) {
  if (timeout <= Duration.zero || timeout > const Duration(minutes: 2)) {
    throw ArgumentError('调用时限必须在 1 微秒到 2 分钟之间');
  }
  return timeout;
}

/// 原生和脚本服务使用相同限额及无共享可变引用的 JSON 值。
Object? _peerJson(Object? value, {bool response = false}) {
  var nodes = 0;
  var units = 0;
  Never invalid() => throw NyxPluginRpcException(
    response ? 'response_too_large' : 'invalid_arguments',
  );
  final maxUnits = response ? 512 * 1024 : 65536;
  final maxBytes = response ? 1024 * 1024 : 128 * 1024;
  Object? copy(Object? item, int depth) {
    if (++nodes > 8192 || depth > 32) invalid();
    if (item is String) {
      units += item.length;
      if (units > maxUnits) invalid();
      return item;
    }
    if (item == null || item is bool) return item;
    if (item is num) {
      if (!item.isFinite || (item is int && item.abs() > 9007199254740991)) {
        invalid();
      }
      return item;
    }
    if (item is List) {
      return List<Object?>.unmodifiable([
        for (final child in item) copy(child, depth + 1),
      ]);
    }
    if (item is Map) {
      final result = <String, Object?>{};
      for (final entry in item.entries) {
        final key = entry.key;
        if (key is! String) invalid();
        units += key.length;
        if (units > maxUnits) invalid();
        result[key] = copy(entry.value, depth + 1);
      }
      return Map<String, Object?>.unmodifiable(result);
    }
    invalid();
  }

  final result = copy(value, 0);
  if (utf8.encode(jsonEncode(result)).length > maxBytes) invalid();
  return result;
}

/// 一个实例只路由当前会话已激活的插件；服务在 activate 提交后对外可见。
final class NyxPluginPeers {
  NyxPluginPeers._(this._host, this._runtime, this._entry);
  final NyxPluginHostContext _host;
  final NyxPluginRuntimeRegistry _runtime;
  final _RuntimePlugin _entry;

  void _require({bool registering = false}) {
    _host._access._check();
    if (_runtime._isActive(_entry) && _host._access._active) return;
    if (registering && _runtime._starting.contains(_entry)) return;
    throw StateError('插件尚未激活');
  }

  List<NyxPluginPeer> list({String? serviceId}) {
    _require(registering: true);
    if (serviceId != null) _peerName(serviceId);
    return List.unmodifiable(
      [
        for (final entry in _runtime._active.values)
          if (entry.access.isCurrent &&
              entry.access._active &&
              (serviceId == null || entry.peerServices.containsKey(serviceId)))
            NyxPluginPeer._(entry),
      ]..sort((a, b) => a.id.compareTo(b.id)),
    );
  }

  NyxPluginPeer? get(String pluginId) {
    _require(registering: true);
    _peerName(pluginId);
    final entry = _runtime._active[pluginId];
    if (entry == null || !entry.access.isCurrent || !entry.access._active) {
      return null;
    }
    return NyxPluginPeer._(entry);
  }

  NyxPluginServiceRegistration registerService(NyxPluginService service) {
    _require(registering: true);
    if (!_entry.peerServices.containsKey(service.id) &&
        _entry.peerServices.length >= 32) {
      throw const NyxPluginRpcException('rpc_limit');
    }
    final registration = _PeerServiceRegistration(
      ++_runtime._peerServiceSequence,
      service,
    );
    final previous = _entry.peerServices[service.id];
    _entry.peerServices[service.id] = registration;
    previous?.revoke();
    if (_runtime._isActive(_entry)) _runtime._notify();
    return NyxPluginServiceRegistration._(
      NyxPluginServiceInfo._(registration),
      () => unregisterService(service.id, registrationId: registration.id),
    );
  }

  bool unregisterService(String id, {int? registrationId}) {
    _require(registering: true);
    final service = _entry.peerServices[id];
    if (service == null ||
        (registrationId != null && service.id != registrationId)) {
      return false;
    }
    _entry.peerServices.remove(id);
    service.revoke();
    if (_runtime._isActive(_entry)) _runtime._notify();
    return true;
  }

  Future<Object?> call(
    String pluginId,
    String serviceId,
    String method, {
    Object? arguments,
    int? registrationId,
    String? parentRequestId,
    Duration timeout = const Duration(seconds: 30),
    NyxPluginCancellationToken? cancellation,
  }) async {
    _require();
    _peerName(pluginId);
    _peerName(serviceId);
    _peerName(method);
    _peerTimeout(timeout);
    if (cancellation?.isCancelled ?? false) {
      throw const NyxPluginRpcException('cancelled');
    }
    final provider = _runtime._active[pluginId];
    if (provider == null ||
        !provider.access.isCurrent ||
        !provider.access._active) {
      throw const NyxPluginRpcException('peer_unavailable');
    }
    final service = provider.peerServices[serviceId];
    if (service == null) {
      throw const NyxPluginRpcException('service_unavailable');
    }
    if (registrationId != null && service.id != registrationId) {
      throw const NyxPluginRpcException('service_revoked');
    }
    final handler = service.service.methods[method];
    if (handler == null) {
      throw const NyxPluginRpcException('method_unavailable');
    }
    if (_runtime._peerCalls.length >= 128 ||
        _runtime._peerCalls.values
                .where((c) => identical(c._caller, _entry))
                .length >=
            32 ||
        _runtime._peerCalls.values
                .where((c) => identical(c._provider, provider))
                .length >=
            32) {
      throw const NyxPluginRpcException('rpc_limit');
    }
    final zoned = Zone.current[_peerInvocationZone];
    final parent = parentRequestId != null
        ? _runtime._peerCalls[parentRequestId]
        : zoned is NyxPluginCallContext && identical(zoned._provider, _entry)
        ? zoned
        : null;
    if (parentRequestId != null &&
        (parent == null || !identical(parent._provider, _entry))) {
      throw const NyxPluginRpcException('invalid_state');
    }
    parent?.checkCurrent();
    final path = parent?._path ?? const <String>[];
    final key = '$pluginId/$serviceId/$method';
    if (path.length >= 16 || path.contains(key)) {
      throw const NyxPluginRpcException('rpc_cycle');
    }
    if (parent != null) {
      final remaining = parent._timeout - parent._clock.elapsed;
      if (remaining < timeout) timeout = remaining;
      if (timeout <= Duration.zero) {
        throw const NyxPluginRpcException('rpc_timeout');
      }
    }
    final input = _peerJson(arguments);
    final context = NyxPluginCallContext._(
      requestId: 'rpc-${++_runtime._peerRequestSequence}',
      caller: _entry,
      provider: provider,
      registration: service,
      method: method,
      path: [...path, key],
      timeout: timeout,
    );
    return _run(context, handler, input, parent, cancellation, timeout);
  }

  Future<Object?> _run(
    NyxPluginCallContext context,
    NyxPluginServiceHandler handler,
    Object? input,
    NyxPluginCallContext? parent,
    NyxPluginCancellationToken? cancellation,
    Duration timeout,
  ) async {
    final done = Completer<Object?>();
    void invalidate(String reason) => context._invalidate(reason);
    void revoked() => invalidate('stale_context');
    void cancelled() => invalidate('cancelled');
    void failed(String reason) {
      if (!done.isCompleted) done.completeError(NyxPluginRpcException(reason));
    }

    _runtime._peerCalls[context.requestId] = context;
    context._registration.calls.add(context);
    context._listeners.add(failed);
    parent?._listeners.add(invalidate);
    _entry.access._revokeListeners.add(revoked);
    context._provider.access._revokeListeners.add(revoked);
    cancellation?._listeners.add(cancelled);
    final timer = Timer(timeout, () => invalidate('rpc_timeout'));
    try {
      if (cancellation?.isCancelled ?? false) cancelled();
      unawaited(
        Future<Object?>.sync(() {
          context.checkCurrent();
          return runZoned(
            () => handler(input, context),
            zoneValues: {_peerInvocationZone: context},
          );
        }).then(
          (value) {
            if (done.isCompleted) return;
            try {
              context.checkCurrent();
              done.complete(_peerJson(value, response: true));
            } on Object catch (error) {
              done.completeError(
                error is NyxPluginRpcException
                    ? error
                    : const NyxPluginRpcException('peer_failed'),
              );
            }
          },
          onError: (Object error, StackTrace _) {
            if (done.isCompleted) return;
            try {
              context.checkCurrent();
              done.completeError(
                error is NyxPluginRpcException &&
                        const {
                          'tool_denied',
                          'tool_unavailable',
                          'invalid_tool_call',
                          'cancelled',
                          'response_too_large',
                        }.contains(error.code)
                    ? error
                    : const NyxPluginRpcException('peer_failed'),
              );
            } on NyxPluginRpcException catch (stale) {
              done.completeError(stale);
            }
          },
        ),
      );
      return await done.future;
    } finally {
      timer.cancel();
      _runtime._peerCalls.remove(context.requestId);
      context._registration.calls.remove(context);
      context._listeners.remove(failed);
      parent?._listeners.remove(invalidate);
      _entry.access._revokeListeners.remove(revoked);
      context._provider.access._revokeListeners.remove(revoked);
      cancellation?._listeners.remove(cancelled);
      context._invalidate('cancelled');
    }
  }

  Future<NyxPluginPeer> waitFor(
    String pluginId, {
    String? serviceId,
    Duration timeout = const Duration(seconds: 30),
    NyxPluginCancellationToken? cancellation,
  }) async {
    _require();
    _peerName(pluginId);
    if (serviceId != null) _peerName(serviceId);
    _peerTimeout(timeout);
    final done = Completer<NyxPluginPeer>();
    void fail(String code) {
      if (!done.isCompleted) done.completeError(NyxPluginRpcException(code));
    }

    void revoked() => fail('stale_context');
    void cancelled() => fail('cancelled');
    void changed() {
      if (done.isCompleted) return;
      if (!_host.isCurrent) {
        revoked();
        return;
      }
      final peer = get(pluginId);
      if (peer != null &&
          (serviceId == null ||
              peer.services.any((value) => value.id == serviceId))) {
        done.complete(peer);
      }
    }

    final sub = _runtime.changes.listen((_) => changed(), onDone: revoked);
    final timer = Timer(timeout, () => fail('rpc_timeout'));
    _host._access._revokeListeners.add(revoked);
    cancellation?._listeners.add(cancelled);
    try {
      if (cancellation?.isCancelled ?? false) {
        cancelled();
      } else {
        changed();
      }
      return await done.future;
    } finally {
      timer.cancel();
      _host._access._revokeListeners.remove(revoked);
      cancellation?._listeners.remove(cancelled);
      await sub.cancel();
    }
  }
}
