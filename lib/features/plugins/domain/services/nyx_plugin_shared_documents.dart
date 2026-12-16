// 声明插件跨会话 JSON 文档端口，按活动插件身份隔离并要求显式修订和幂等身份。
part of 'nyx_plugin_sdk.dart';

abstract interface class NyxPluginSharedDocumentPorts {
  Future<List<Map<String, Object?>>> listSharedDocuments(
    NyxPluginAccess access, String namespace);

  Future<Map<String, Object?>> replaceSharedDocument(
    NyxPluginAccess access, {
    required String namespace,
    required String id,
    required int expectedRevision,
    required String operationId,
    required String requestDigest,
    required Map<String, Object?> values,
    int? expectedSessionRevision,
  });
}

extension NyxPluginSharedDocumentsApi on NyxPluginHostContext {
  void _requireSharedDocumentPermission({bool write = false}) {
    _access._check();
    if (!release.manifest.contributions.permissions.contains('storage.local')) {
      throw const NyxPluginRpcException('permission_denied');
    }
    if (write) _requireActiveAccess(_access);
  }

  NyxPluginSharedDocumentPorts get _sharedDocumentOwner =>
      _ports is NyxPluginSharedDocumentPorts ? _ports as NyxPluginSharedDocumentPorts
      : throw UnsupportedError('宿主未提供跨会话文档端口');

  Future<List<Map<String, Object?>>> listSharedDocuments(String namespace) {
    _requireSharedDocumentPermission();
    return _access._call(() async => [for (final item in
      await _sharedDocumentOwner.listSharedDocuments(_access, namespace)) _resourceMap(item)]);
  }

  Future<Map<String, Object?>> replaceSharedDocument({
    required String namespace,
    required String id,
    required int expectedRevision,
    required String operationId,
    required String requestDigest,
    required Map<String, Object?> values,
    int? expectedSessionRevision,
  }) {
    _requireSharedDocumentPermission(write: true);
    final copy = _resourceMap(values);
    return _access._call(() async => _resourceMap(await _sharedDocumentOwner.replaceSharedDocument(
      _access, namespace: namespace, id: id, expectedRevision: expectedRevision,
      operationId: operationId, requestDigest: requestDigest, values: copy,
      expectedSessionRevision: expectedSessionRevision)));
  }
}
