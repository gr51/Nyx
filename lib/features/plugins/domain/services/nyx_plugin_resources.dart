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
  }) : content = _resourceMap(content);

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

/// 角色只读能力独立于资源正文 CRUD，不隐式提供共享卡片的写权限。
abstract interface class NyxPluginCharacterReadPorts {
  Future<Map<String, Object?>> readCurrentCharacter(NyxPluginAccess access);
}

// 资源原文允许超过变量配额，二进制文档传输仍使用现有 16 MiB 上限。
Map<String, Object?> _resourceMap(Map<String, Object?> value) {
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
  if (utf8.encode(jsonEncode(result)).length > 16 * 1024 * 1024) {
    throw ArgumentError('资源文档超过 16 MiB');
  }
  return result;
}
