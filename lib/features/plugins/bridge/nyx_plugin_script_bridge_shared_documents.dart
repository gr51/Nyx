// 将跨会话插件 JSON 文档映射到 SDK，正文复用通用字节传输而不受小 RPC 配额截断。
part of 'nyx_plugin_script_bridge.dart';

extension _ScriptSharedDocuments on NyxPluginScriptBridge {
  Future<Object?> _sharedDocuments(String operation, Map<String, Object?> args) {
    switch (operation) {
      case 'sharedDocuments.list':
        return _encodeJsonDocument(_host.listSharedDocuments(_string(args, 'namespace')));
      case 'sharedDocuments.replace':
        return _encodeJsonDocument(_host.replaceSharedDocument(
          namespace: _string(args, 'namespace'), id: _string(args, 'id'),
          expectedRevision: _integer(args, 'expectedRevision') ?? -1,
          operationId: _string(args, 'operationId'), requestDigest: _string(args, 'requestDigest'),
          expectedSessionRevision: _integer(args, 'expectedSessionRevision'),
          values: _decodeResourceContent(args, key: 'valuesBytes')));
      default: throw _failure('unavailable');
    }
  }
}
