// 读取外部资源文件时共用的小工具：解析 JSON 根对象、整理名称、把数值收进允许范围。
import 'dart:convert';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_import.dart';

final _controls = RegExp(r'[\x00-\x1f\x7f]');

/// The JSON object [bytes] hold. Throws [ResourceImportException] when they
/// are not JSON text, or not an object.
Map<String, dynamic> importJsonObject(List<int> bytes) {
  final Object? root;
  try {
    root = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw const ResourceImportException(ResourceImportIssue.unreadable);
  }
  if (root is! Map<String, dynamic>) {
    throw const ResourceImportException(ResourceImportIssue.unrecognized);
  }
  return root;
}

/// [value] on a single line and no longer than [max]; empty when it is not
/// text or holds none.
String importLine(Object? value, {int max = ResourceCatalogLimits.name}) {
  var text = value is String ? value.replaceAll(_controls, ' ').trim() : '';
  if (text.length > max) text = text.substring(0, max).trim();
  return text;
}

/// A name for something imported: [value], else [fallback], else a stand-in.
String importLabel(Object? value, String fallback) {
  final text = importLine(value);
  if (text.isNotEmpty) return text;
  final other = importLine(fallback);
  return other.isEmpty ? '未命名' : other;
}

/// [value] rounded and kept within [min] and [max], or [fallback] when it is
/// not a number.
int importBounded(Object? value, int fallback, int max, {int min = 0}) =>
    value is num && value.isFinite ? value.round().clamp(min, max) : fallback;
