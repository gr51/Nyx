// 复用共享 JSON 检查器，独立限制世界书原始文档的字节、深度、节点和数值。
import 'dart:convert';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/worldbook_character_filter.dart';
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

// 独立世界书字段优先，其次是卡内词条及其扩展字段中的旧写法。
Iterable<({Map<String, dynamic> object, String key})>
stWorldbookCharacterFilterFields(Map<String, dynamic> raw) sync* {
  for (final key in const ['characterFilter', 'character_filter']) {
    if (raw.containsKey(key)) yield (object: raw, key: key);
  }
  final extensions = raw['extensions'];
  if (extensions is Map<String, dynamic>) {
    for (final key in const ['character_filter', 'characterFilter']) {
      if (extensions.containsKey(key)) yield (object: extensions, key: key);
    }
  }
}

/// 只投影能完整解释的筛选；不裁剪名单，以免改变排除范围。
({bool blocked, WorldbookCharacterFilter? rule}) stWorldbookCharacterFilter(
  Map<String, dynamic> raw,
) {
  for (final field in stWorldbookCharacterFilterFields(raw)) {
    final value = field.object[field.key];
    if (value == null) continue;
    final rule = decodeWorldbookCharacterFilter(value);
    return (blocked: rule == null, rule: rule?.hasSelectors == true ? rule : null);
  }
  return (blocked: false, rule: null);
}

WorldbookCharacterFilter? decodeWorldbookCharacterFilter(Object? value) {
  if (value is! Map<String, dynamic> || value.isEmpty ||
      value.keys.any((key) => !const {'isExclude', 'names', 'tags'}.contains(key))) {
    return null;
  }
  final isExclude = value['isExclude'];
  if (value.containsKey('isExclude') && isExclude is! bool) return null;
  List<String>? selectors(String key) {
    if (!value.containsKey(key)) return const [];
    final items = value[key];
    if (items is! List || items.length > ResourceCatalogLimits.keys ||
        items.any((item) => item is! String)) {
      return null;
    }
    final strings = items.cast<String>();
    return WorldbookCharacterFilter.validSelectors(strings) ? strings : null;
  }

  final names = selectors('names');
  final tags = selectors('tags');
  if (names == null || tags == null) return null;
  return WorldbookCharacterFilter(isExclude: isExclude == true, names: names, tags: tags);
}

Map<String, Object> encodeWorldbookCharacterFilter(WorldbookCharacterFilter? rule) => {
  'isExclude': rule?.isExclude ?? false,
  'names': rule?.names ?? const <String>[],
  'tags': rule?.tags ?? const <String>[],
};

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
