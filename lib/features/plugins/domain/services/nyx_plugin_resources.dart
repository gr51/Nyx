// 定义完整资源文档端口，默认会话隔离覆盖，工坊正文写入要求显式全局作用域。
part of 'nyx_plugin_sdk.dart';

enum NyxResourceScope { session, global }

enum NyxResourceKind { worldbook, regex, preset }

/// 内容沿用资源所有者的存储投影，正文与目录各自保留真实修订号。
final class NyxPluginResourceDocument {
  NyxPluginResourceDocument({
    required this.kind,
    required this.scope,
    required this.catalogRevision,
    required Map<String, Object?> content,
  }) : content = _resourceMap(content, maxBytes: null);

  final NyxResourceKind kind;
  final NyxResourceScope scope;
  final int catalogRevision;
  final Map<String, Object?> content;
  String get id => content['id'] as String;
  int get revision => content['revision'] as int;
  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'scope': scope.name,
    'catalogRevision': catalogRevision,
    'content': content,
  };
}

/// 可选可用性端口；已实现公共契约的宿主仍须如实报告是否装配真实资源 owner。
abstract interface class NyxPluginResourceAvailabilityPorts {
  bool get resourceOwnerAvailable;
}

/// 独立可选端口，已有只支持引用覆盖的宿主无需实现正文编辑。
abstract interface class NyxPluginResourceDocumentPorts {
  Future<Map<String, Object?>> readResourceCatalog(
    NyxPluginAccess access,
    NyxResourceScope scope,
  );
  Future<List<Map<String, Object?>>> listResourceDocuments(
    NyxPluginAccess access,
    NyxResourceKind kind,
    NyxResourceScope scope,
  );
  Future<NyxPluginResourceDocument?> readResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    NyxResourceScope scope,
  );
  Future<List<NyxPluginResourceDocument?>> readResourceDocuments(
    NyxPluginAccess access,
    NyxResourceKind kind,
    List<String> ids,
    NyxResourceScope scope,
  );
  Future<NyxPluginResourceDocument> createResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    Map<String, Object?> content,
    NyxResourceScope scope, {
    required int expectedCatalogRevision,
  });
  Future<NyxPluginResourceDocument> updateResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    Map<String, Object?> content,
    NyxResourceScope scope, {
    required int expectedRevision,
    required int expectedCatalogRevision,
    void Function(int committedSessionRevision)? onCommitted,
  });
  Future<void> deleteResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    NyxResourceScope scope, {
    required int expectedRevision,
    required int expectedCatalogRevision,
  });
  Future<NyxPluginResourceDocument?> readCurrentPreset(NyxPluginAccess access);
  Future<Map<String, Object?>?> readCurrentPersona(NyxPluginAccess access);
  Future<Map<String, Object?>?> readCurrentModel(NyxPluginAccess access);
}

/// 整个有序集合的可选原子写端口，不回退到逐条 CRUD。
abstract interface class NyxPluginResourceCollectionPorts {
  static const maxItems = 128;

  /// 当前仅支持 regex/global，替换共享目录中 scriptType 为 global 的子集。
  /// list/get(global) 也能读其他来源；这些文档不属于本集合，直接回填会被拒绝。
  /// items 是 resources.get 的完整 content；已有 ID 携带当前修订，新 ID 为 0。
  /// 返回 {kind, scope, catalogRevision, items: [{id, revision}]}，顺序同输入。
  Future<Map<String, Object?>> replaceResourceCollection(
    NyxPluginAccess access,
    NyxResourceKind kind,
    List<Map<String, Object?>> items,
    NyxResourceScope scope, {
    required int expectedCatalogRevision,
  });
}

extension NyxPluginResourceCollectionApi on NyxPluginResources {
  Future<Map<String, Object?>> replaceCollection(
    NyxResourceKind kind,
    List<Map<String, Object?>> items, {
    NyxResourceScope scope = NyxResourceScope.session,
    required int expectedCatalogRevision,
  }) async {
    _require('resources.write');
    if (kind != NyxResourceKind.regex || scope != NyxResourceScope.global) {
      throw UnsupportedError('当前仅支持全局正则集合替换');
    }
    if (expectedCatalogRevision < 0 ||
        expectedCatalogRevision > 9007199254740991) {
      throw ArgumentError('资源目录修订无效');
    }
    if (items.length > NyxPluginResourceCollectionPorts.maxItems) {
      throw ArgumentError('资源集合最多 128 项');
    }
    final ports = _ports;
    if (ports is! NyxPluginResourceCollectionPorts ||
        ports is NyxPluginResourceAvailabilityPorts &&
            !(ports as NyxPluginResourceAvailabilityPorts)
                .resourceOwnerAvailable) {
      throw UnsupportedError('宿主尚未提供资源集合原子替换能力');
    }
    final copied = (_resourceMap({'items': items})['items']! as List)
        .cast<Map<String, Object?>>();
    return _writeDocument(
      scope,
      () async => _resourceMap(
        await (ports as NyxPluginResourceCollectionPorts)
            .replaceResourceCollection(
              _access,
              kind,
              copied,
              scope,
              expectedCatalogRevision: expectedCatalogRevision,
            ),
      ),
    );
  }
}

/// 角色只读能力独立于资源正文 CRUD，不隐式提供共享卡片的写权限。
abstract interface class NyxPluginCharacterReadPorts {
  Future<Map<String, Object?>> readCurrentCharacter(NyxPluginAccess access);
}

// 完整资源正文不设序列化字节上限；其他共享 JSON 调用沿用原有配额。
Map<String, Object?> _resourceMap(
  Map<String, Object?> value, {
  int? maxBytes = 16 * 1024 * 1024,
}) {
  var nodes = 0;
  final active = Set<Object>.identity();
  Object? freeze(Object? item, int depth) {
    if (depth > 48 || ++nodes > 262144) {
      throw ArgumentError('资源文档嵌套或节点数量超限');
    }
    if (item == null ||
        item is String ||
        item is bool ||
        item is num && item.isFinite) {
      return item;
    }
    if (item is Map && item.keys.every((key) => key is String)) {
      if (!active.add(item)) throw ArgumentError('资源文档包含循环引用');
      try {
        return Map<String, Object?>.unmodifiable({
          for (final entry in item.entries)
            entry.key as String: freeze(entry.value, depth + 1),
        });
      } finally {
        active.remove(item);
      }
    }
    if (item is List) {
      if (!active.add(item)) throw ArgumentError('资源文档包含循环引用');
      try {
        return List<Object?>.unmodifiable([
          for (final child in item) freeze(child, depth + 1),
        ]);
      } finally {
        active.remove(item);
      }
    }
    throw ArgumentError('资源文档必须是 JSON');
  }

  final result = freeze(value, 0) as Map<String, Object?>;
  if (maxBytes != null && utf8.encode(jsonEncode(result)).length > maxBytes) {
    throw ArgumentError('资源文档超过 $maxBytes 字节');
  }
  return result;
}
