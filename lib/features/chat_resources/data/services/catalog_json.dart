// 严格读取资源目录 JSON 的字段：键集合必须完全一致，类型不符即视为损坏。
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/repositories/resource_catalog_repository.dart';

/// [value] as an object with exactly [keys]; anything else is malformed.
Map<String, dynamic> jsonObject(Object? value, Set<String> keys) {
  if (value is! Map<String, dynamic> ||
      value.length != keys.length ||
      !value.keys.every(keys.contains)) {
    throw const FormatException();
  }
  return value;
}

/// A list of at most [max] items. A longer one is refused as too large.
List<dynamic> jsonList(
  Map<String, dynamic> map,
  String key, {
  int max = ResourceCatalogLimits.resourcesPerKind,
}) {
  final value = map[key];
  if (value is! List) throw const FormatException();
  if (value.length > max) {
    throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
  }
  return value;
}

String jsonString(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! String) throw const FormatException();
  return value;
}

int jsonInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int) throw const FormatException();
  return value;
}

bool jsonBool(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! bool) throw const FormatException();
  return value;
}
