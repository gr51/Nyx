// 在 Drift SQLite 中原子维护回收站热索引和完整快照，并保留目标确认后清理的恢复契约。
import 'dart:typed_data';

import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/core/storage/database_driver_port.dart';
import 'package:nyx/core/storage/drift_database_driver.dart';
import 'package:nyx/core/storage/repository_operation_gate.dart';
import 'package:nyx/core/storage/sqlite_document_batch.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/core/storage/sqlite_driver_store.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/trash_item.dart';
import '../../domain/repositories/trash_repository.dart';
import '../services/trash_codec.dart';
import '../services/trash_migration.dart';

final class LocalTrashRepository
    implements RecoverableTrashRepository, BackupWriterLifecycleOwner {
  LocalTrashRepository({
    AtomicDocumentFile? document,
    SqliteNamespaceStore? store,
    DatabaseDriverPort? driver,
    this._clock = DateTime.now,
  }) : _document = document ?? const AtomicDocumentFile(
         fileName: documentFileName,
         maxBytes: maxBytes,
       ),
       _store = store ?? _openStore(driver, document),
       _ownsStore = store == null;

  static const documentFileName = TrashMigration.fileName;
  static const namespace = TrashMigration.namespace;
  static const payloadNamespace = TrashMigration.payloadNamespace;
  static const maxItems = TrashCodec.maxItems;
  static const maxBytes = TrashCodec.maxBytes;
  static const maxPayloadBytes = TrashCodec.maxPayloadBytes;
  static const _manifestKey = TrashMigration.manifestKey;

  static SqliteNamespaceStore _openStore(
    DatabaseDriverPort? driver,
    AtomicDocumentFile? document,
  ) {
    if (driver != null) return driver.openDocumentStore();
    return (document == null
            ? const DriftDatabaseDriver()
            : DriftDatabaseDriver(documentsDirectory: document.documentsDirectory))
        .openDocumentStore();
  }

  final AtomicDocumentFile _document;
  final SqliteNamespaceStore _store;
  final bool _ownsStore;
  final DateTime Function() _clock;
  final _operations = RepositoryOperationGate();
  Future<void>? _initialization;
  Future<void>? _closing;

  SqliteAtomicBatchStore get _batch {
    final store = _store;
    if (store is SqliteAtomicBatchStore) return store as SqliteAtomicBatchStore;
    throw const SqliteStoreException(
      SqliteStoreIssue.unavailable, 'Trash requires atomic SQLite batches',
    );
  }

  // 同目录实例共享队列，不创建锁文件；目标仓储回调不得持有数据队列。
  AtomicDocumentFile get _restoreQueue => AtomicDocumentFile(
    fileName: '${_document.fileName}.restore-lock',
    maxBytes: 1,
    documentsDirectory: _document.documentsDirectory,
  );

  /// 可在启动时显式迁移；普通操作首次使用时也会迁移。
  Future<void> initialize() => _operations.run(_ensureMigrated);

  Future<void> _ensureMigrated() => _initialization ??= Future<void>.microtask(
    () => TrashMigration(_document, _store, _batch, _clock).run(),
  ).then<void>((_) {}, onError: (Object error, StackTrace stack) {
    _initialization = null;
    Error.throwWithStackTrace(error, stack);
  });

  Future<T> _run<T>(Future<T> Function() action) => _operations.run(() async {
    await _ensureMigrated();
    return action();
  });

  Future<T> _withIndex<T>(Future<T> Function(_TrashIndex state) action) =>
      _document.exclusive(() async {
        for (var attempt = 0; ; attempt++) {
          try {
            final state = await _readIndex();
            try {
              return await action(state);
            } on FormatException {
              // 其他连接可能已原子删除旧块；先区分代际变化与稳定快照损坏。
              await _verifyIndex(state);
              rethrow;
            }
          } on SqliteStoreException catch (error) {
            if (error.issue != SqliteStoreIssue.conflict || attempt == 3) rethrow;
          }
        }
      });

  @override
  Future<TrashItem> moveToTrash(TrashItem item) => _run(() {
    ({TrashIndexEntry entry, Uint8List payload})? prepared;
    return _withIndex((state) async {
      final now = _clock().toUtc();
      if (item.isExpired(now: now)) {
        throw ArgumentError.value(item.id, 'item', 'Trash item is expired');
      }
      if (state.byId.containsKey(item.id)) {
        throw const FormatException('Duplicate trash item id');
      }
      final expired = state.expired(now);
      final candidate = prepared ??= TrashCodec.prepare(item, newOpaqueId());
      TrashCodec.checkCapacity([
        for (final entry in state.byId.values)
          if (!entry.item.isExpired(now: now)) entry,
        candidate.entry,
      ]);
      await _change(state, remove: expired, add: candidate);
      return item;
    });
  });

  @override
  Future<List<TrashItem>> list({TrashItemCategory? category}) => _run(
    () => _withIndex((state) async {
      final now = _clock().toUtc();
      final selected = [
        for (final entry in state.byId.values)
          if (!entry.item.isExpired(now: now) &&
              (category == null || entry.item.category == category)) entry,
      ]..sort((a, b) {
        final time = b.item.deletedAt.compareTo(a.item.deletedAt);
        return time == 0 ? a.item.id.compareTo(b.item.id) : time;
      });
      final items = <TrashItem>[
        for (final entry in selected) await _loadItem(entry),
      ];
      await _change(state, remove: state.expired(now));
      return List<TrashItem>.unmodifiable(items);
    }),
  );

  @override
  Future<TrashItem?> takeForRestore(String id) => _run(
    () => _withIndex((state) async {
      final now = _clock().toUtc();
      final entry = state.live(id, now);
      final item = entry == null ? null : await _loadItem(entry);
      await _change(state, remove: [...state.expired(now), ?entry]);
      return item;
    }),
  );

  @override
  Future<bool> permanentlyDelete(String id) => _run(
    () => _withIndex((state) async {
      final now = _clock().toUtc();
      final entry = state.live(id, now);
      await _change(state, remove: [...state.expired(now), ?entry]);
      return entry != null;
    }),
  );

  @override
  Future<int> cleanExpired({DateTime? now}) => _run(
    () => _withIndex((state) async {
      final expired = state.expired((now ?? _clock()).toUtc());
      await _change(state, remove: expired);
      return expired.length;
    }),
  );

  @override
  Future<bool> restore(
    String id,
    Future<bool> Function(TrashItem item) restoreItem,
  ) => _run(() => _restoreQueue.exclusive(() async {
    final snapshot = await _withIndex((state) async {
      final now = _clock().toUtc();
      final entry = state.live(id, now);
      if (entry == null) {
        await _change(state, remove: state.expired(now));
        return null;
      }
      final item = await _loadItem(entry);
      // 加载分块期间也可能有其他连接删除并重建同 ID 条目。
      await _verifyIndex(state);
      return (entry: entry, item: item);
    });
    if (snapshot == null || !await restoreItem(snapshot.item)) return false;
    await _withIndex((state) async {
      final now = _clock().toUtc();
      final entry = state.live(id, now);
      // 回调可进入其他仓储；重读后只清理本次确认恢复的快照世代。
      await _change(state, remove: [
        ...state.expired(now),
        if (entry != null && entry.token == snapshot.entry.token) entry,
      ]);
    });
    return true;
  }));

  Future<_TrashIndex> _readIndex() async {
    final rows = await _store.readNamespace(namespace);
    SqliteRecord? manifest;
    final entries = <String, TrashIndexEntry>{};
    final tokens = <String>{};
    for (final row in rows) {
      if (row.key == _manifestKey) {
        TrashMigration.checkManifest(row);
        manifest = row;
        continue;
      }
      final entry = TrashCodec.decodeIndex(row.document);
      if (row.namespace != namespace || row.revision != 1 ||
          row.key != TrashCodec.indexKey(entry.item.id) ||
          entries.containsKey(entry.item.id) || !tokens.add(entry.token)) {
        throw const FormatException('Invalid trash index identity');
      }
      entries[entry.item.id] = entry;
    }
    if (manifest == null) throw const FormatException('Trash manifest is missing');
    TrashCodec.checkCapacity(entries.values);
    return _TrashIndex(manifest, entries);
  }

  Future<TrashItem> _loadItem(TrashIndexEntry entry) async {
    final bytes = BytesBuilder(copy: false);
    for (var index = 0; index < entry.chunkCount; index++) {
      final key = TrashCodec.payloadKey(entry, index);
      final row = await _store.read(payloadNamespace, key);
      if (row == null || row.revision != 1 ||
          row.namespace != payloadNamespace || row.key != key) {
        throw const FormatException('Trash payload chunk is missing or invalid');
      }
      bytes.add(TrashCodec.decodeChunk(row.document, entry, index));
    }
    return TrashCodec.restorePayload(entry, bytes.takeBytes());
  }

  Future<void> _verifyIndex(_TrashIndex state) => _batch.applyDocumentBatch(
    expected: [
      TrashMigration.expect(state.manifest, revision: state.manifest.revision),
    ],
    upserts: const [],
    deletes: const [],
  );

  Future<void> _change(
    _TrashIndex state, {
    required List<TrashIndexEntry> remove,
    ({TrashIndexEntry entry, Uint8List payload})? add,
  }) async {
    if (remove.isEmpty && add == null) {
      // 没有清理写入时也校验读时代际，不把跨连接拼接出的旧快照发布给调用方。
      await _verifyIndex(state);
      return;
    }
    final manifest = state.manifest;
    final stamp = _clock().toUtc();
    final additions = add == null ? const <SqliteRecord>[] : TrashMigration.recordsFor(add, stamp);
    final deletions = [
      for (final entry in remove) ...[
        SqliteDocumentKey(namespace: namespace, key: TrashCodec.indexKey(entry.item.id)),
        for (var index = 0; index < entry.chunkCount; index++)
          SqliteDocumentKey(namespace: payloadNamespace, key: TrashCodec.payloadKey(entry, index)),
      ],
    ];
    // 标记修订串行化容量和过期决策；事务只更改本批次涉及的索引与块。
    await _batch.applyDocumentBatch(
      expected: [
        TrashMigration.expect(manifest, revision: manifest.revision),
        for (final row in additions) TrashMigration.expect(row, revision: null),
        for (final key in deletions)
          SqliteDocumentExpectation(namespace: key.namespace, key: key.key, revision: 1),
      ],
      upserts: [
        SqliteRecord(
          namespace: namespace,
          key: _manifestKey,
          revision: manifest.revision + 1,
          document: manifest.document,
          updatedAt: stamp,
        ),
        ...additions,
      ],
      deletes: deletions,
    );
  }

  @override
  void pauseForBackup() => _operations.pause();

  @override
  Future<void> drainForBackup() async {
    final closing = _closing;
    try {
      await Future.wait<void>([
        _operations.drain(),
        ?closing,
      ]);
    } finally {
      // close 在业务排空后仍会异步释放自有连接，恢复屏障必须等待释放完成。
      await _closing;
    }
  }

  @override
  Future<void> resumeAfterBackup() async => _operations.resume();

  @override
  void retireAfterRestore() => _operations.retire();

  /// 先退役并排空整个操作。注入的共享连接由调用方在排空后关闭。
  Future<void> close() {
    _operations.retire();
    return _closing ??= Future<void>.microtask(() async {
      await _operations.drain(reportFailures: false);
      if (_ownsStore) {
        final store = _store;
        if (store is SqliteDriverStore) {
          await store.closeWithTimeout(const Duration(seconds: 5));
        } else {
          await store.close();
        }
      }
    }).then<void>((_) {}, onError: (Object error, StackTrace stack) {
      _closing = null;
      Error.throwWithStackTrace(error, stack);
    });
  }
}

final class _TrashIndex {
  const _TrashIndex(this.manifest, this.byId);
  final SqliteRecord manifest;
  final Map<String, TrashIndexEntry> byId;

  List<TrashIndexEntry> expired(DateTime now) => [
    for (final entry in byId.values)
      if (entry.item.isExpired(now: now)) entry,
  ];

  TrashIndexEntry? live(String id, DateTime now) {
    final entry = byId[id];
    return entry == null || entry.item.isExpired(now: now) ? null : entry;
  }
}
