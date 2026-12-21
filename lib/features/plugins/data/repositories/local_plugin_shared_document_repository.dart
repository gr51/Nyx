// 按插件身份持久化跨会话 JSON 文档，以单文件 CAS 同时提交值、单调修订及幂等回执。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/core/storage/json_cas_document.dart';
import 'package:nyx/core/storage/strict_json.dart';

/// 不以会话或 release 摘要分区；升级后仍能读取原插件的数据，回执另绑定包摘要。
final class LocalPluginSharedDocumentRepository {
  const LocalPluginSharedDocumentRepository({
    this.file = const AtomicDocumentFile(fileName: fileName, maxBytes: maxBytes),
  });

  static const fileName = 'nyx-plugin-shared-documents-v1.json';
  static const maxBytes = 1024 * 1024 * 1024;
  final AtomicDocumentFile file;
  static final _changes = StreamController<void>.broadcast();
  Stream<void> get changes => _changes.stream;

  Future<List<Map<String, Object?>>> list(String pluginId, String namespace) =>
      file.exclusive(() async {
        _identity(pluginId); _identity(namespace);
        final root = decode(await file.read());
        return [for (final row in root)
          if (row['pluginId'] == pluginId && row['namespace'] == namespace) _snapshot(row)];
      });

  Future<Map<String, Object?>> replace({
    required String pluginId,
    required String pluginDigest,
    required String namespace,
    required String id,
    required int expectedRevision,
    required String operationId,
    required String requestDigest,
    required Map<String, Object?> values,
    required void Function() checkCurrent,
  }) => file.exclusive(() async {
    _identity(pluginId); _identity(namespace); _identity(id);
    checkCurrent();
    final before = await file.read();
    final rows = decode(before);
    final index = rows.indexWhere((row) => row['pluginId'] == pluginId &&
        row['namespace'] == namespace && row['id'] == id);
    final row = index < 0 ? <String, Object?>{'pluginId': pluginId,
      'namespace': namespace, 'id': id, 'values': <String, Object?>{}} : rows[index];
    final owner = _owner(row);
    final next = owner.commit(pluginId: pluginId, pluginDigest: pluginDigest,
      operationId: operationId, requestDigest: requestDigest,
      expectedRevision: expectedRevision, values: values);
    checkCurrent();
    if (next.replay) return {..._snapshot(row), 'replay': true};
    if (index < 0 &&
        rows
                .where(
                  (row) =>
                      row['pluginId'] == pluginId &&
                      row['namespace'] == namespace,
                )
                .length >=
            64) {
      throw StateError('limit');
    }
    final saved = <String, Object?>{...row,
      'values': jsonDecode(jsonEncode(values)), 'metadata': next.metadata};
    if (index < 0) { rows.add(saved); } else { rows[index] = saved; }
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({'version': 1, 'documents': rows})));
    await file.replace(expected: before, next: bytes, isCurrent: () { checkCurrent(); return true; });
    _changes.add(null);
    checkCurrent();
    return {..._snapshot(saved), 'replay': false};
  });

  static Map<String, Object?> _snapshot(Map<String, Object?> row) {
    final owner = _owner(row);
    return {'id': row['id'], 'revision': owner.revision, 'values': owner.values};
  }

  static JsonCasDocument _owner(Map<String, Object?> row) {
    final identity = jsonEncode([row['pluginId'], row['namespace'], row['id']]);
    return JsonCasDocument.read(
      ownerId: 'plugin-shared:${sha256.convert(utf8.encode(identity))}',
      values: Map<String, Object?>.from(row['values']! as Map),
      metadata: row['metadata'],
    );
  }

  /// 同一解码器供加载和备份核验使用，损坏文件不以空集合替代。
  static List<Map<String, Object?>> decode(List<int>? bytes) {
    if (bytes == null) return [];
    if (bytes.length > maxBytes) throw StateError('limit');
    final root = decodeStrictJson(bytes, maxBytes: maxBytes, maxDepth: 40);
    if (root is! Map<String, Object?> ||
        root.length != 2 ||
        root['version'] != 1 ||
        root['documents'] is! List) {
      throw const FormatException('Invalid shared documents');
    }
    final rows = <Map<String, Object?>>[], seen = <String>{};
    final counts = <String, int>{};
    for (final raw in root['documents']! as List) {
      if (raw is! Map<String, Object?> ||
          raw.keys.any(
            (key) => !const {
              'pluginId',
              'namespace',
              'id',
              'values',
              'metadata',
            }.contains(key),
          ) ||
          raw['values'] is! Map<String, Object?>) {
        throw const FormatException('Invalid shared document');
      }
      for (final key in ['pluginId', 'namespace', 'id']) { _identity(raw[key]); }
      final group = jsonEncode([raw['pluginId'], raw['namespace']]);
      final count = (counts[group] ?? 0) + 1;
      if (count > 64 || !seen.add(jsonEncode([raw['pluginId'], raw['namespace'], raw['id']]))) {
        throw const FormatException('Duplicate shared document');
      }
      counts[group] = count;
      _owner(raw);
      rows.add(raw);
    }
    return rows;
  }

  static void _identity(Object? value) {
    if (value is! String ||
        value.isEmpty ||
        value.length > 128 ||
        value.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw StateError('invalid');
    }
  }
}
