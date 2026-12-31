// 桥接插件私有 JSON 记录与异步自定义宏，复用文档注册及统一任务通道。
part of 'nyx_plugin_script_bridge.dart';

extension _ScriptUtilityOperations on NyxPluginScriptBridge {
  Future<Object?> _records(String operation, Map<String, Object?> args) async {
    final collection = _string(args, 'collection');
    switch (operation) {
      case 'records.read':
        return (await _host.records.read(collection)).toJson();
      case 'records.get':
        return _host.records.get(collection, _string(args, 'id'));
      case 'records.put':
      case 'records.remove':
        final expected = _integer(args, 'expectedRevision');
        if (expected == null) throw _failure('invalid_arguments');
        final id = _string(args, 'id');
        if (operation == 'records.put' && !args.containsKey('value')) {
          throw _failure('invalid_arguments');
        }
        final result = operation == 'records.put'
            ? await _host.records.put(
                collection,
                id,
                args['value'],
                expectedRevision: expected,
              )
            : await _host.records.remove(
                collection,
                id,
                expectedRevision: expected,
              );
        return result.toJson();
      default:
        throw _failure('unknown_operation');
    }
  }

  Future<Object?> _macros(String operation, Map<String, Object?> args) async {
    switch (operation) {
      case 'macros.expand':
        if (args.keys.any((key) => key != 'text' && key != 'textBytes') ||
            args.containsKey('text') == args.containsKey('textBytes')) {
          throw _failure('invalid_arguments');
        }
        final expanded = await _host.macros.expand(
          args.containsKey('textBytes')
              ? utf8.decode(_scriptBytes(args['textBytes']))
              : _string(args, 'text'),
        );
        final bytes = utf8.encode(expanded);
        return bytes.length > 64 * 1024 ? _bytes.encode(bytes) : expanded;
      case 'macros.unregister':
        final id = _string(args, 'id');
        final key = 'macro/$id';
        if (!_matchesRegistration(key, args)) return false;
        final removed = _host.macros.unregister(id);
        _releaseRegistration(key);
        return removed;
      case 'macros.register':
        final name = _scriptIdentifier(args, 'name');
        final callback = _scriptIdentifier(args, 'callbackId');
        final registrationId = _installScriptRegistration(
          'macro/$name',
          callback,
          () {
            _host.macros.register(name, (argument, context) async {
              context.checkCurrent();
              final result = await _callback(callback, {
                'argument': argument,
                'context': {
                  'pluginId': context.pluginId,
                  'sessionId': context.sessionId,
                },
              }, revoked: context.revoked);
              context.checkCurrent();
              if (result is! String) throw _failure('invalid_arguments');
              return result;
            }, priority: _scriptPriority(args));
          },
        );
        return {'id': name, 'registrationId': registrationId};
      default:
        throw _failure('unknown_operation');
    }
  }
}
