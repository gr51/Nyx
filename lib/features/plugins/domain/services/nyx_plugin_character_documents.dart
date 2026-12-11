// 提供完整公开角色文档的插件 SDK 与 CAS 契约，文档内部协议由调用插件映射。
part of 'nyx_plugin_sdk.dart';

/// 已过宿主公开投影的角色文档；不包含本机私有字段或磁盘路径。
final class NyxPluginCharacterDocument {
  NyxPluginCharacterDocument({
    required this.characterId,
    required Map<String, Object?> content,
  }) : content = _resourceMap(content, maxBytes: null);

  /// 供宿主在后台 Isolate 已完成 JSON 解码与隔离投影时复用，避免主线程二次深拷贝大文档。
  NyxPluginCharacterDocument.decoded({
    required this.characterId,
    required this.content,
  });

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

/// 可选的版本化读取：调用方带回上次取得的修订，正文未变化时不重复传输；
/// 可选传入 [fields] 点分字段路径，仅返回所需子树以减少大文档编解码与跨桥传输。
abstract interface class NyxPluginCharacterDocumentRevisionPorts {
  Future<Map<String, Object?>> readCharacterDocumentVersioned(
    NyxPluginAccess access,
    String idOrName,
    String? revision, {
    List<String>? fields,
  });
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

  /// 修订一致时只返回 {unchanged: true, revision}，正文变化时附带完整文档或指定字段投影。
  Future<Map<String, Object?>> readVersioned(
    String idOrName, {
    String? revision,
    List<String>? fields,
  }) {
    final owner = _ports;
    if (owner is! NyxPluginCharacterDocumentRevisionPorts) {
      throw UnsupportedError('宿主未提供角色文档版本读取');
    }
    final validatedFields = _validateProjectionFields(fields);
    return _access._call(() async {
      final result = await (owner as NyxPluginCharacterDocumentRevisionPorts)
          .readCharacterDocumentVersioned(
            _access,
            idOrName,
            revision,
            fields: validatedFields,
          );
      if (result['unchanged'] == true) {
        return _resourceMap(result, maxBytes: null);
      }
      return Map<String, Object?>.unmodifiable(result);
    });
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
    bool alreadyIsolated = false,
  }) {
    _access._check();
    _requireActiveAccess(_access);
    // 在进入异步宿主前冻结完整 CAS 输入；若调用方刚在独立 Isolate 解码且无外部共享引用，则跳过主线程二次深拷贝。
    final next = alreadyIsolated
        ? content
        : _resourceMap(content, maxBytes: null);
    final before = alreadyIsolated
        ? expected
        : _resourceMap(expected, maxBytes: null);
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

final _projectionFieldPattern = RegExp(
  r'^[A-Za-z0-9_$-]+(?:\.[A-Za-z0-9_$-]+){0,7}$',
);

List<String>? _validateProjectionFields(List<String>? fields) {
  if (fields == null) return null;
  if (fields.isEmpty || fields.length > 32) {
    throw ArgumentError('投影字段列表无效');
  }
  for (final path in fields) {
    if (path.isEmpty ||
        path.length > 128 ||
        !_projectionFieldPattern.hasMatch(path)) {
      throw ArgumentError('投影字段路径无效: $path');
    }
  }
  return List<String>.unmodifiable(fields);
}
