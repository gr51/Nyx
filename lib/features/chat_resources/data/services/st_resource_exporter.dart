// 将目录快照编码成 SillyTavern 可导入的世界书与正则JSON，无文件或UI依赖。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'bounded_resource_json.dart';
import 'st_regex_exporter.dart';
import 'st_worldbook_exporter.dart';

const stResourceExportMaxBytes = 4194304;
Uint8List exportStResource(CatalogResource resource) {
  final Object value;
  try {
    value = switch (resource) {
      Worldbook book => exportStWorldbookDocument(book),
      RegexRule rule => exportStRegexScript(rule),
      _ => throw ArgumentError.value(resource.kind, 'resource.kind'),
    };
  } on ResourceJsonLimit {
    throw const StResourceExportTooLarge();
  } on ResourceCatalogException catch (error) {
    if (error.issue == ResourceCatalogIssue.tooLarge) {
      throw const StResourceExportTooLarge();
    }
    throw ArgumentError('Invalid resource source <redacted>');
  } on FormatException {
    throw ArgumentError('Invalid resource source <redacted>');
  }
  final bytes = Uint8List.fromList(
    utf8.encode(const JsonEncoder.withIndent('  ').convert(value)),
  );
  if (bytes.length > stResourceExportMaxBytes) {
    throw const StResourceExportTooLarge();
  }
  return bytes;
}

String stResourceExportFilename(CatalogResource resource) {
  final safe = resource.name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f\x7f-\x9f]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^\.+'), '')
      .trim();
  var end = safe.length > 80 ? 80 : safe.length;
  if (end > 0 && end < safe.length &&
      safe.codeUnitAt(end - 1) >= 0xd800 && safe.codeUnitAt(end - 1) <= 0xdbff) {
    end--;
  }
  final stem = safe.isEmpty ? 'resource' : safe.substring(0, end);
  return '$stem.json';
}

final class StResourceExportTooLarge implements Exception {
  const StResourceExportTooLarge();
}
