// 在通用宿主中转交插件跨会话文档，持久化前重验插件租约与可选会话修订。
part of 'chat_native_plugin_host.dart';

extension ChatNativePluginSharedDocuments on ChatNativePluginHost {
  Future<List<Map<String, Object?>>> listPluginSharedDocuments(
    NyxPluginAccess access, String namespace) async {
    _conversationRequire(access, 'storage.local');
    final rows = await sharedDocuments.list(access.pluginId, namespace);
    _conversationRequire(access, 'storage.local');
    return rows;
  }

  Future<Map<String, Object?>> replacePluginSharedDocument(
    NyxPluginAccess access, {
    required String namespace,
    required String id,
    required int expectedRevision,
    required String operationId,
    required String requestDigest,
    required Map<String, Object?> values,
    int? expectedSessionRevision,
  }) {
    final session = model.currentSession;
    void check() {
      _conversationRequire(access, 'storage.local');
      if (!identical(model.currentSession, session) ||
          expectedSessionRevision != null && session?.revision != expectedSessionRevision) {
        throw const NyxPluginRpcException('stale_context');
      }
    }
    check();
    return sharedDocuments.replace(pluginId: access.pluginId, pluginDigest: access.digest,
      namespace: namespace, id: id, expectedRevision: expectedRevision,
      operationId: operationId, requestDigest: requestDigest, values: values, checkCurrent: check);
  }
}
