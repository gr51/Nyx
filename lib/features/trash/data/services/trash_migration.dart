// 一次性迁移旧回收站 JSON，在同一 SQLite 事务中发布完成标记、索引和完整快照。
import 'dart:typed_data';

import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/core/storage/sqlite_document_batch.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import 'trash_codec.dart';

final class TrashMigration {
  const TrashMigration(this.document, this.store, this.batch, this.clock);

  static const namespace = 'trash_v1';
  static const payloadNamespace = 'trash_payloads_v1';
  static const manifestKey = 'meta:manifest';
  static const fileName = 'nyx-trash-v1.json';
  static const _manifestDocument = <String, Object?>{'version': 1};

  final AtomicDocumentFile document;
  final SqliteNamespaceStore store;
  final SqliteAtomicBatchStore batch;
  final DateTime Function() clock;

  Future<void> run() => document.exclusive(() async {
    var marker = await store.read(namespace, manifestKey);
    if (marker == null) {
      if ((await store.readNamespace(namespace)).isNotEmpty ||
          (await store.readNamespace(payloadNamespace)).isNotEmpty) {
        // 并发连接可能刚完成发布；没有完成标记则拒绝覆盖现有行。
        marker = await store.read(namespace, manifestKey);
        if (marker == null) {
          throw const FormatException('Trash migration marker is missing');
        }
      } else {
        marker = await _publish(await document.read());
      }
    }
    checkManifest(marker);
  });

  Future<SqliteRecord> _publish(Uint8List? source) async {
    final prepared = [
      for (final item in TrashCodec.decodeLegacy(source))
        TrashCodec.prepare(item, newOpaqueId()),
    ];
    TrashCodec.checkCapacity(prepared.map((item) => item.entry));
    final stamp = clock().toUtc();
    final marker = SqliteRecord(
      namespace: namespace,
      key: manifestKey,
      revision: 1,
      document: _manifestDocument,
      updatedAt: stamp,
    );
    final rows = [
      marker,
      for (final item in prepared) ...recordsFor(item, stamp),
    ];
    try {
      await batch.applyDocumentBatch(
        expected: [for (final row in rows) expect(row, revision: null)],
        upserts: rows,
        deletes: const [],
      );
      return marker;
    } on SqliteStoreException catch (error) {
      if (error.issue != SqliteStoreIssue.conflict) rethrow;
      final published = await store.read(namespace, manifestKey);
      if (published == null) rethrow;
      return published;
    }
  }

  static void checkManifest(SqliteRecord marker) {
    final fields = strictObject(marker.document, const {'version'});
    if (marker.namespace != namespace || marker.key != manifestKey ||
        marker.revision < 1 || fields['version'] is! int || fields['version'] != 1) {
      throw const FormatException('Invalid trash migration marker');
    }
  }

  static List<SqliteRecord> recordsFor(
    ({TrashIndexEntry entry, Uint8List payload}) prepared,
    DateTime stamp,
  ) {
    final entry = prepared.entry;
    return [
      SqliteRecord(
        namespace: namespace,
        key: TrashCodec.indexKey(entry.item.id),
        revision: 1,
        document: TrashCodec.encodeIndex(entry),
        updatedAt: stamp,
      ),
      for (var index = 0; index < entry.chunkCount; index++)
        SqliteRecord(
          namespace: payloadNamespace,
          key: TrashCodec.payloadKey(entry, index),
          revision: 1,
          document: TrashCodec.encodeChunk(entry, prepared.payload, index),
          updatedAt: stamp,
        ),
    ];
  }

  static SqliteDocumentExpectation expect(SqliteRecord row, {required int? revision}) =>
      SqliteDocumentExpectation(namespace: row.namespace, key: row.key, revision: revision);
}
