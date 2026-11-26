// 读取有界的正则来源对象，保留全部未知字段并区分超限与非法 JSON。
import 'dart:convert';

import '../../domain/models/regex_script_source.dart';
import '../../domain/models/resource_catalog_limits.dart';
import 'bounded_resource_json.dart';

Map<String, dynamic> readRegexScriptSource(RegexScriptSource source) {
  if (source.document.length > ResourceCatalogLimits.regexSourceBytes ||
      utf8.encode(source.document).length >
          ResourceCatalogLimits.regexSourceBytes) {
    throw const ResourceJsonLimit();
  }
  if (!ResourceCatalogLimits.validLabel(
    source.fallbackName,
    ResourceCatalogLimits.name,
  )) {
    throw const FormatException();
  }
  final value = decodeBoundedResourceJson(
    source.document,
    maxDepth: ResourceCatalogLimits.regexSourceDepth,
    maxItems: ResourceCatalogLimits.regexSourceItems,
  );
  if (value is! Map<String, dynamic>) {
    throw const FormatException();
  }
  final pattern = value['findRegex'];
  final replacement = value['replaceString'] ?? '';
  if (pattern is! String ||
      pattern.isEmpty ||
      pattern.contains('\u0000') ||
      replacement is! String ||
      replacement.contains('\u0000')) {
    throw const FormatException();
  }
  if (pattern.length > ResourceCatalogLimits.pattern ||
      replacement.length > ResourceCatalogLimits.replacement ||
      regexTrimSourceTooLarge(value['trimStrings'])) {
    throw const ResourceJsonLimit();
  }
  return value;
}

bool regexTrimSourceTooLarge(Object? value) =>
    value is List &&
    (value.length > ResourceCatalogLimits.trimStrings ||
        value.any(
          (trim) =>
              trim is String && trim.length > ResourceCatalogLimits.trimString,
        ));
