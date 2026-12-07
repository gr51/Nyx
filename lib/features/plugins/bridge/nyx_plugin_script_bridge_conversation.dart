// 通过有界字节文档传输公开会话快照和原子提交，保持普通桥接帧的大小限制。
part of 'nyx_plugin_script_bridge.dart';

extension _ScriptConversation on NyxPluginScriptBridge {
  Future<Object?> _conversationOperation(
    String operation,
    Map<String, Object?> args,
  ) async {
    final Map<String, Object?> result;
    switch (operation) {
      case 'conversation.snapshot':
        if (args.isNotEmpty) throw _failure('invalid_arguments');
        result = await _host.readConversation();
      case 'conversation.commit':
        if (args.keys.any(
              (key) => !const {
                'expectedRevision',
                'operationId',
                'change',
                'changeBytes',
              }.contains(key),
            ) ||
            args.containsKey('change') == args.containsKey('changeBytes')) {
          throw _failure('invalid_arguments');
        }
        final change = args.containsKey('changeBytes')
            ? _decodeResourceContent(args, key: 'changeBytes')
            : _map(args['change']);
        result = await _host.commitConversation(
          expectedRevision: _resourceRevision(args, 'expectedRevision'),
          operationId: _string(args, 'operationId'),
          change: change,
        );
      case 'conversation.history.read':
        if (args.keys.any((key) => key != 'id')) {
          throw _failure('invalid_arguments');
        }
        result = await _host.readConversationHistory(_string(args, 'id'));
      default:
        throw _failure('unsupported');
    }
    _check();
    return _bytes.encode(utf8.encode(jsonEncode(result)));
  }
}
