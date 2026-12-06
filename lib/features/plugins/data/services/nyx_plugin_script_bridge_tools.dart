// 将函数工具注册、明确选择、取消与自动回填循环接入同一脚本文档任务通道。
part of 'nyx_plugin_script_bridge.dart';

extension _ScriptToolOperations on NyxPluginScriptBridge {
  Future<Object?> _toolOperation(
    String operation,
    Map<String, Object?> args,
  ) async {
    switch (operation) {
      case 'tools.list':
        return [
          for (final tool in _host.tools.list(
            includePeers: _boolean(args, 'includePeers', false),
          ))
            _toolJson(tool),
        ];
      case 'tools.register':
        final definition = NyxPluginToolDefinition(
          name: _string(args, 'name'),
          parameters: _map(args['parameters']),
          displayName: _nullableString(args, 'displayName') ?? '',
          description: _nullableString(args, 'description') ?? '',
          readOnly: _boolean(args, 'readOnly', false),
        );
        final callbackId = _string(args, 'callbackId');
        _claimCallback(callbackId);
        try {
          final registration = _host.tools.register(
            definition,
            (arguments, context) => _callback(
              callbackId,
              {
                'arguments': arguments,
                'context': {
                  'requestId': context.requestId,
                  'sessionId': context.sessionId,
                  'callerPluginId': context.callerPluginId,
                  'providerPluginId': context.providerPluginId,
                  'registrationId': context.registrationId,
                },
              },
              revoked: context.revoked,
              timeout: const Duration(minutes: 2),
            ),
          );
          final key = 'tool/${definition.name}';
          _releaseRegistration(key);
          _registrations[key] = [callbackId];
          _registrationVersions[key] = registration.info.registrationId;
          return {
            'id': definition.name,
            'registrationId': registration.info.registrationId,
          };
        } on Object {
          _callbacks.remove(callbackId);
          rethrow;
        }
      case 'tools.unregister':
        final name = _string(args, 'id');
        final key = 'tool/$name';
        if (!_matchesRegistration(key, args)) return false;
        final removed = _host.tools.unregister(
          name,
          registrationId: _integer(args, 'registrationId'),
        );
        _releaseRegistration(key);
        return removed;
      case 'tools.invoke':
        return _host.tools.invoke(
          _resolveTool(args),
          _optionalMap(args, 'arguments'),
          timeout: Duration(milliseconds: _integer(args, 'timeoutMs') ?? 30000),
          cancellationToken:
              (Zone.current[_scriptTaskZone] as _ScriptTask?)?.cancellation,
          parentRequestId: _nullableString(args, 'parentRequestId'),
        );
      default:
        throw _failure('unknown_operation');
    }
  }

  NyxPluginToolInfo _resolveTool(Map<String, Object?> value) =>
      _host.tools.resolve(
        _string(value, 'pluginId'),
        _string(value, 'serviceId'),
        _integer(value, 'registrationId') ?? -1,
      );

  Object? _runToolGeneration(
    Map<String, Object?> args,
    NyxRawGenerationRequest request,
  ) {
    final options = _optionalMap(args, 'limits');
    final limits = NyxAgentLimits(
      maxRounds: _integer(options, 'maxRounds') ?? 8,
      maxToolCalls: _integer(options, 'maxToolCalls') ?? 32,
      parallelism: _integer(options, 'parallelism') ?? 4,
      timeout: Duration(milliseconds: _integer(options, 'timeoutMs') ?? 120000),
      toolTimeout: Duration(
        milliseconds: _integer(options, 'toolTimeoutMs') ?? 30000,
      ),
    );
    final tools = args['selectedTools'] == null
        ? null
        : [
            for (final value in _list(args, 'selectedTools'))
              _resolveTool(_map(value)),
          ];
    return _longOperation(args, () async {
      final result = await _host.generation.runTools(
        request,
        tools: tools,
        limits: limits,
      );
      if (result == null) return null;
      final value = {
        'result': result.result.toJson(),
        'stopReason': result.stopReason.name,
        'rounds': result.rounds,
        'toolCalls': result.toolCalls,
        'messages': [
          for (final message in result.messages) _messageJson(message),
        ],
      };
      // 完整历史通过有界字节通道返回，不扩大普通消息大小或丢弃供应商签名。
      return _bytes.encode(utf8.encode(jsonEncode(value)));
    }, cancel: request.cancellationToken?.cancel);
  }
}

Map<String, Object?> _toolJson(NyxPluginToolInfo tool) => {
  'pluginId': tool.pluginId,
  'serviceId': tool.serviceId,
  'registrationId': tool.registrationId,
  'modelName': tool.modelName,
  'name': tool.definition.name,
  'displayName': tool.definition.displayName,
  'description': tool.definition.description,
  'readOnly': tool.definition.readOnly,
  'parameters': tool.definition.schema.value,
};
