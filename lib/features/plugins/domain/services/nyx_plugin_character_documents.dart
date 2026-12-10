// 提供完整公开角色文档的插件 SDK 与 CAS 契约，文档内部协议由调用插件映射。
part of 'nyx_plugin_sdk.dart';

/// 已过宿主公开投影的角色文档；不包含本机私有字段或磁盘路径。
final class NyxPluginCharacterDocument {
  NyxPluginCharacterDocument({
    required this.characterId,
    required Map<String, Object?> content,
  }) : content = _resourceMap(content, maxBytes: null);

  final String characterId;
  final Map<String, Object?> content;

  Map<String, Object?> toJson() => {
    'characterId': characterId,
    'content': content,
  };
}

/// 完整文档写入保留角色身份、托管素材与私有状态，且必须比较先前公开快照。
abstract interface class NyxPluginCharacterDocumentPorts {
  bool get characterDocumentsAvailable;

  Future<NyxPluginCharacterDocument?> readCharacterDocument(
    NyxPluginAccess access,
    String idOrName,
  );

  Future<Map<String, Object?>> replaceCharacterDocument(
    NyxPluginAccess access,
    String characterId,
    Map<String, Object?> content, {
    required Map<String, Object?> expected,
    Uint8List? portrait,
  });
}

/// 可选的版本化读取：调用方带回上次取得的修订，正文未变化时不重复传输。
abstract interface class NyxPluginCharacterDocumentRevisionPorts {
  Future<Map<String, Object?>> readCharacterDocumentVersioned(
    NyxPluginAccess access,
    String idOrName,
    String? revision,
  );
}

/// 提供当前角色的只读展示投影，变量读取权限与会话租约由宿主复核。
abstract interface class NyxPluginCharacterPresentationPorts {
  bool get characterPresentationAvailable;

  Future<Map<String, Object?>> readCharacterPresentation(
    NyxPluginAccess access,
  );
}

extension NyxPluginCharacterDocumentAccess on NyxPluginCharacters {
  NyxPluginCharacterDocuments get documents =>
      NyxPluginCharacterDocuments._(_access, _ports);
}

/// 通用宿主只读写公开文档，不解释任何第三方扩展、脚本树或命名空间。
final class NyxPluginCharacterDocuments {
  NyxPluginCharacterDocuments._(this._access, this._ports);

  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;

  NyxPluginCharacterDocumentPorts get _owner =>
      _ports is NyxPluginCharacterDocumentPorts
      ? _ports as NyxPluginCharacterDocumentPorts
      : throw UnsupportedError('宿主未提供公开角色文档端口');

  Future<NyxPluginCharacterDocument?> read([String idOrName = 'current']) =>
      _access._call(() => _owner.readCharacterDocument(_access, idOrName));

  /// 修订一致时只返回 {unchanged: true, revision}，正文变化时附带完整文档。
  Future<Map<String, Object?>> readVersioned(
    String idOrName, {
    String? revision,
  }) {
    final owner = _ports;
    if (owner is! NyxPluginCharacterDocumentRevisionPorts) {
      throw UnsupportedError('宿主未提供角色文档版本读取');
    }
    return _access._call(
      () async => _resourceMap(
        await (owner as NyxPluginCharacterDocumentRevisionPorts)
            .readCharacterDocumentVersioned(_access, idOrName, revision),
      ),
    );
  }

  /// 返回当前角色 ID、会话 revision 与已完成条件、模板和格式化的 statusHud。
  /// 展示投影独立于可写 content，不参与完整角色文档的 CAS。
  Future<Map<String, Object?>> presentation() {
    final owner = _ports;
    if (owner is! NyxPluginCharacterPresentationPorts) {
      throw UnsupportedError('宿主未提供角色展示投影端口');
    }
    return _access._call(
      () async => _resourceMap(
        await (owner as NyxPluginCharacterPresentationPorts)
            .readCharacterPresentation(_access),
      ),
    );
  }

  Future<Map<String, Object?>> replace(
    String characterId,
    Map<String, Object?> content, {
    required Map<String, Object?> expected,
    List<int>? portrait,
    int? expectedSessionRevision,
  }) {
    _access._check();
    _requireActiveAccess(_access);
    // 在进入异步宿主前冻结完整 CAS 输入，不能让排队期间的可变对象改变待写稿。
    final next = _resourceMap(content, maxBytes: null);
    final before = _resourceMap(expected, maxBytes: null);
    final portraitSnapshot = portrait == null
        ? null
        : Uint8List.fromList(portrait);
    Future<Map<String, Object?>> write() => _access._call(
      () => _owner.replaceCharacterDocument(
        _access,
        characterId,
        next,
        expected: before,
        portrait: portraitSnapshot,
      ),
    );
    if (expectedSessionRevision == null) return write();
    if (expectedSessionRevision < 0 ||
        expectedSessionRevision >= 9007199254740991) {
      throw ArgumentError('会话修订无效');
    }
    final revisions = _ports;
    if (revisions is! NyxPluginConversationRevisionPorts) {
      throw UnsupportedError('宿主未提供会话修订检查');
    }
    return _access.runWithCurrentCheck(() {
      if ((revisions as NyxPluginConversationRevisionPorts)
              .readConversationRevision(_access) !=
          expectedSessionRevision) {
        throw StateError('conflict');
      }
    }, write);
  }
}
