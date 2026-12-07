// 将会话内插件发现与服务调用桥接到统一可取消任务通道。
part of 'nyx_plugin_script_bridge.dart';

extension _ScriptPeerOperations on NyxPluginScriptBridge {
  Future<Object?> _peers(String operation, Map<String, Object?> args) async {
    final cancellation =
        (Zone.current[_scriptTaskZone] as _ScriptTask?)?.cancellation;
    switch (operation) {
      case 'plugins.list':
        return _host.plugins
            .list(serviceId: _nullableString(args, 'serviceId'))
            .map(_peerJsonDescriptor)
            .toList();
      case 'plugins.get':
        final peer = _host.plugins.get(_string(args, 'pluginId'));
        return peer == null ? null : _peerJsonDescriptor(peer);
      case 'plugins.waitFor':
        return _peerJsonDescriptor(
          await _host.plugins.waitFor(
            _string(args, 'pluginId'),
            serviceId: _nullableString(args, 'serviceId'),
            timeout: Duration(
              milliseconds: (_integer(args, 'timeoutMs') ?? 30000),
            ),
            cancellation: cancellation,
          ),
        );
      case 'plugins.call':
        return _host.plugins.call(
          _string(args, 'pluginId'),
          _string(args, 'serviceId'),
          _string(args, 'method'),
          arguments: args['arguments'],
          registrationId: args.containsKey('registrationId')
              ? _integer(args, 'registrationId')
              : null,
          parentRequestId: _nullableString(args, 'parentRequestId'),
          timeout: Duration(
            milliseconds: (_integer(args, 'timeoutMs') ?? 30000),
          ),
          cancellation: cancellation,
        );
      case 'plugins.registerService':
        return _registerPeerService(args);
      case 'plugins.unregisterService':
        final id = _string(args, 'id');
        final key = 'service/$id';
        if (!_matchesRegistration(key, args)) return false;
        final removed = _host.plugins.unregisterService(
          id,
          registrationId: args.containsKey('registrationId')
              ? _integer(args, 'registrationId')
              : null,
        );
        _releaseRegistration(key);
        return removed;
      default:
        throw _failure('unknown_operation');
    }
  }

  Object _registerPeerService(Map<String, Object?> args) {
    final id = _string(args, 'id');
    final callbackId = _string(args, 'callbackId');
    final methods = _scriptStrings(args['methods']);
    if (methods.isEmpty ||
        methods.length > 32 ||
        methods.toSet().length != methods.length) {
      throw _failure('invalid_arguments');
    }
    final service = NyxPluginService(
      id: id,
      version: _nullableString(args, 'version') ?? '1.0.0',
      description: _nullableString(args, 'description') ?? '',
      methods: {
        for (final method in methods)
          method: (arguments, context) => _callback(
            callbackId,
            {
              'method': method,
              'arguments': arguments,
              'context': {
                'requestId': context.requestId,
                'sessionId': context.sessionId,
                'callerPluginId': context.callerPluginId,
                'callerDigest': context.callerDigest,
                'providerPluginId': context.providerPluginId,
                'serviceId': context.serviceId,
                'serviceVersion': context.serviceVersion,
                'registrationId': context.registrationId,
              },
            },
            revoked: context.revoked,
            timeout: const Duration(minutes: 2),
          ),
      },
    );
    _claimCallback(callbackId);
    try {
      final registration = _host.plugins.registerService(service);
      final key = 'service/$id';
      _releaseRegistration(key);
      _registrations[key] = [callbackId];
      _registrationVersions[key] = registration.info.registrationId;
      return _peerServiceJson(registration.info);
    } on Object {
      _callbacks.remove(callbackId);
      rethrow;
    }
  }
}

Map<String, Object?> _peerJsonDescriptor(NyxPluginPeer peer) => {
  'id': peer.id,
  'name': peer.name,
  'version': peer.version,
  'digest': peer.digest,
  'services': peer.services.map(_peerServiceJson).toList(),
};

Map<String, Object?> _peerServiceJson(NyxPluginServiceInfo service) => {
  'id': service.id,
  'version': service.version,
  'description': service.description,
  'registrationId': service.registrationId,
  'methods': service.methods,
};
