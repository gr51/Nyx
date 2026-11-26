// 复用共享 JSON 检查器，独立限制世界书原始文档的字节、深度、节点和数值。
import 'dart:convert';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'bounded_resource_json.dart';

const worldbookSourceMaxBytes = ResourceCatalogLimits.worldbookSource;
// Includes card wrappers and nested unknown extensions; catalog stays at 8.
const worldbookSourceMaxDepth = 16;

Map<String, dynamic> readWorldbookJson(List<int> bytes) {
  if (bytes.length > worldbookSourceMaxBytes) {
    throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
  }
  final Object? value;
  try {
    value = decodeBoundedResourceJson(
      utf8.decode(bytes),
      maxDepth: worldbookSourceMaxDepth,
      maxItems: ResourceCatalogLimits.worldbookSourceNodes,
    );
  } on ResourceJsonLimit {
    throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
  } on ResourceJsonNonFinite {
    throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
  } on FormatException {
    throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
  }
  if (value is! Map<String, dynamic>) {
    throw const FormatException();
  }
  var nodes = 0;
  void check(Object? item) {
    if (++nodes > ResourceCatalogLimits.worldbookSourceNodes) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    if (item is Map<String, dynamic>) {
      for (final child in item.values) {
        check(child);
      }
    } else if (item is List) {
      for (final child in item) {
        check(child);
      }
    }
  }
  check(value);
  return value;
}

Map<String, dynamic> readWorldbookDocument(String document) =>
    readWorldbookJson(utf8.encode(document));

/// Locates the original book without removing wrapper or card extensions.
Map<String, dynamic>? stWorldbookIn(Map<String, dynamic> root) {
  if (root['entries'] != null) {
    return root;
  }
  final data = root['data'];
  if (data is! Map<String, dynamic>) {
    return null;
  }
  if (data['entries'] != null) {
    return data;
  }
  final embedded = data['character_book'];
  return embedded is Map<String, dynamic> ? embedded : null;
}
