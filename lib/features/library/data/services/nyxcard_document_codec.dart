// 解析受字节数限制的 NyxCard 声明式 JSON 文档，不执行其中脚本。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/core/storage/strict_json.dart';

import '../../domain/models/character_import_limits.dart';

const nyxCardDocumentFormat = 'nyxcard';
const nyxCardDocumentVersion = 1;

/// 对象和数组各占一层，根对象计为第一层。
const maxNyxCardDocumentDepth = 16;

sealed class NyxCardDocumentResult {
  const NyxCardDocumentResult();
}

final class NyxCardDocumentSuccess extends NyxCardDocumentResult {
  const NyxCardDocumentSuccess(this.document);

  final Map<String, Object?> document;
}

final class NyxCardDocumentFailure extends NyxCardDocumentResult {
  const NyxCardDocumentFailure(this.issue);

  final NyxCardDocumentIssue issue;
}

enum NyxCardDocumentIssue {
  tooLarge,
  invalidUtf8,
  invalidJson,
  invalidEnvelope,
  unsupportedFormat,
  unsupportedVersion,
}

/// 只解析文档信封并保留 card JSON 数据，不映射到当前角色模型。
NyxCardDocumentResult decodeNyxCardDocument(Uint8List bytes) {
  if (bytes.length > maxCardDocumentBytes) {
    return const NyxCardDocumentFailure(NyxCardDocumentIssue.tooLarge);
  }

  final String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    return const NyxCardDocumentFailure(NyxCardDocumentIssue.invalidUtf8);
  }

  final Object? decoded;
  try {
    decoded = decodeStrictJsonText(text, maxDepth: maxNyxCardDocumentDepth);
  } on FormatException {
    return const NyxCardDocumentFailure(NyxCardDocumentIssue.invalidJson);
  }
  return decodeNyxCardObject(decoded);
}

/// 校验已解析的 JSON 对象；原始文档应使用字节入口检查重复键。
NyxCardDocumentResult decodeNyxCardObject(Object? decoded) {
  if (decoded is! Map<String, Object?> ||
      !decoded.containsKey('format') ||
      !decoded.containsKey('version') ||
      !decoded.containsKey('card')) {
    return const NyxCardDocumentFailure(NyxCardDocumentIssue.invalidEnvelope);
  }
  final format = decoded['format'];
  if (format is! String || format != nyxCardDocumentFormat) {
    return const NyxCardDocumentFailure(NyxCardDocumentIssue.unsupportedFormat);
  }
  final version = decoded['version'];
  if (version is! int || version != nyxCardDocumentVersion) {
    return const NyxCardDocumentFailure(NyxCardDocumentIssue.unsupportedVersion);
  }
  if (decoded['card'] is! Map<String, Object?>) {
    return const NyxCardDocumentFailure(NyxCardDocumentIssue.invalidEnvelope);
  }

  try {
    return NyxCardDocumentSuccess(
      _freezeJson(decoded, 0) as Map<String, Object?>,
    );
  } on FormatException {
    return const NyxCardDocumentFailure(NyxCardDocumentIssue.invalidJson);
  }
}

// 根对象计为第一层；只有对象和数组增加嵌套深度。
Object? _freezeJson(Object? value, int parentDepth) {
  if (value == null || value is String || value is num || value is bool) {
    return value;
  }
  final depth = parentDepth + 1;
  if (depth > maxNyxCardDocumentDepth) {
    throw const FormatException('Document nesting limit');
  }
  if (value is Map<String, Object?>) {
    return Map<String, Object?>.unmodifiable({
      for (final entry in value.entries) entry.key: _freezeJson(entry.value, depth),
    });
  }
  if (value is List<Object?>) {
    return List<Object?>.unmodifiable(value.map((item) => _freezeJson(item, depth)));
  }
  throw const FormatException('Invalid JSON value');
}
