// 严格读取资源目录 JSON 的字段：键集合必须完全一致，类型不符即视为损坏。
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

/// A typed list, optionally bounded for a finite format field.
List<dynamic> jsonList(
  Map<String, dynamic> map,
  String key, {
  int? max,
}) {
  final value = map[key];
  if (value is! List) throw const FormatException();
  if (max != null && value.length > max) {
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

/// A string list, optionally bounded for a finite format field.
List<String> jsonStrings(
  Map<String, dynamic> map,
  String key, {
  int? max,
}) {
  final values = jsonList(map, key, max: max);
  if (values.any((value) => value is! String)) throw const FormatException();
  return values.cast<String>();
}

/// A value that may be null; any other type than [T] is malformed.
T? jsonOptional<T extends Object>(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value != null && value is! T) throw const FormatException();
  return value as T?;
}

/// The value of [values] stored by its name.
T jsonEnum<T extends Enum>(
  List<T> values,
  Map<String, dynamic> map,
  String key,
) {
  final name = jsonString(map, key);
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw const FormatException();
}
