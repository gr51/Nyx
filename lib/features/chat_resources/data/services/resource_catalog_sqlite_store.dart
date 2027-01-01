// 以独立 Drift SQLite 库按条目存储共享资源目录，支持首次 JSON 原子迁移与增量事务提交。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'catalog_json.dart';
import 'resource_catalog_file_store.dart';
import 'resource_catalog_mapper.dart';
import 'resource_catalog_work.dart';

typedef _RawMetaRow = ({
  int version,
  int revision,
  String? defaultPresetId,
  String defaultWorldbookIdsJson,
  String characterBindingsJson,
});

typedef _RawItemRow = ({
  String id,
  String kind,
  String name,
  int revision,
  int position,
  String payload,
});

typedef _EncodedCatalogRows = ({
  _RawMetaRow meta,
  List<_RawItemRow> items,
});

typedef _EncodedDiffRows = ({
  _RawMetaRow meta,
  List<_RawItemRow> upserts,
});

final class ResourceCatalogSqliteStore {
  const ResourceCatalogSqliteStore({
    this.fileStore = const ResourceCatalogFileStore(),
  });

  static const fileName = 'chat-resource-catalog.sqlite';
  static const legacyJsonFileName = ResourceCatalogFileStore.fileName;
  static const migratedJsonFileName = 'chat-resource-catalog.json.migrated';
  static const schemaVersion = 1;

  final ResourceCatalogFileStore fileStore;

  static final _databases = <String, Future<_ResourceCatalogDatabase>>{};
  static Future<void>? _pendingClose;

  static String _directoryKey(Directory directory) =>
      Platform.isWindows ? directory.path.toLowerCase() : directory.path;

  static void _setupDatabase(sqlite.Database database) {
    database.execute('PRAGMA busy_timeout = 5000');
    final mode = database
        .select('PRAGMA journal_mode')
        .single
        .values
        .first
        ?.toString()
        .toLowerCase();
    if (mode != 'wal') {
      database.execute('PRAGMA journal_mode = WAL');
    }
    database.execute('PRAGMA synchronous = NORMAL');
  }

  /// Closes all open catalog SQLite connections cleanly so backup/restore can
  /// replace files without open file handles or stale WAL state.
  static Future<void> closeAll() async {
    final pending = _pendingClose;
    if (pending != null) {
      await pending;
    }
    if (_databases.isEmpty) return;
    final entries = _databases.values.toList();
    _databases.clear();
    final closing = Future<void>(() async {
      for (final future in entries) {
        try {
          final db = await future;
          try {
            await db.customSelect('PRAGMA wal_checkpoint(TRUNCATE)').get();
          } catch (_) {
            // Best-effort WAL truncate before closing.
          }
          await db.close();
        } catch (_) {
          // Best-effort close on teardown/restore invalidation.
        }
      }
    });
    _pendingClose = closing;
    try {
      await closing;
    } finally {
      if (identical(_pendingClose, closing)) {
        _pendingClose = null;
      }
    }
  }

  /// Schedules closing all open connections from a synchronous invalidation
  /// hook; subsequent store operations await completion before reopening.
  static void scheduleCloseAll() {
    unawaited(closeAll());
  }

  Future<_ResourceCatalogDatabase> _open(Directory directory) async {
    final pending = _pendingClose;
    if (pending != null) await pending;

    final key = _directoryKey(directory);
    final existing = _databases[key];
    if (existing != null) return existing;

    final sw = Stopwatch()..start();
    final file = File.fromUri(directory.uri.resolve(fileName));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
    }

    final opening = Future<_ResourceCatalogDatabase>(() async {
      final db = _ResourceCatalogDatabase(
        NativeDatabase.createInBackground(
          file,
          readPool: 0,
          setup: _setupDatabase,
        ),
      );
      try {
        await db.customSelect('PRAGMA user_version').getSingle();
        debugPrint(
          '[ResourceCatalogSqlite] open in ${sw.elapsedMilliseconds}ms',
        );
        return db;
      } catch (_) {
        await db.close();
        rethrow;
      }
    });

    _databases[key] = opening;
    try {
      return await opening;
    } catch (_) {
      if (identical(_databases[key], opening)) {
        _databases.remove(key);
      }
      rethrow;
    }
  }

  Future<bool> hasLegacyJson(Directory directory) async {
    final file = File.fromUri(directory.uri.resolve(legacyJsonFileName));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    return type != FileSystemEntityType.notFound;
  }

  Future<bool> _hasSqliteFile(Directory directory) async {
    final file = File.fromUri(directory.uri.resolve(fileName));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.file) {
      throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
    }
    return true;
  }

  /// Imports `chat-resource-catalog.json` into SQLite inside a single
  /// transaction whenever the legacy JSON file exists (first upgrade or
  /// post-restore). Renames the JSON to `.migrated` only after commit.
  Future<ResourceCatalogSnapshot?> _migrateLegacyJsonIfNeeded(
    Directory directory,
  ) async {
    if (!await hasLegacyJson(directory)) return null;
    final sw = Stopwatch()..start();
    final bytes = await fileStore.read(directory);
    if (bytes == null) return null;

    final snapshot = await loadResourceCatalog(bytes);
    final encoded = await _encodeFullCatalogRows(snapshot, bytes.length);
    final db = await _open(directory);
    await db.transaction(() async {
      await db.customStatement('DELETE FROM catalog_items');
      await db.customStatement('DELETE FROM catalog_meta');
      await _insertMeta(db, encoded.meta);
      if (encoded.items.isNotEmpty) {
        await db.batch((batch) {
          for (final item in encoded.items) {
            batch.customStatement(
              'INSERT INTO catalog_items '
              '(id, kind, name, revision, position, payload) '
              'VALUES (?, ?, ?, ?, ?, ?)',
              [
                item.id,
                item.kind,
                item.name,
                item.revision,
                item.position,
                item.payload,
              ],
            );
          }
        });
      }
    });

    final legacyFile = File.fromUri(directory.uri.resolve(legacyJsonFileName));
    final migratedFile = File.fromUri(
      directory.uri.resolve(migratedJsonFileName),
    );
    final migratedType = await FileSystemEntity.type(
      migratedFile.path,
      followLinks: false,
    );
    if (migratedType == FileSystemEntityType.file) {
      await migratedFile.delete();
    }
    await legacyFile.rename(migratedFile.path);

    debugPrint(
      '[ResourceCatalogSqlite] migrated legacy json: '
      'items=${encoded.items.length} revision=${snapshot.revision} '
      'in ${sw.elapsedMilliseconds}ms',
    );
    return snapshot;
  }

  Future<int?> readRevision(Directory directory) async {
    if (await hasLegacyJson(directory)) return null;
    if (!await _hasSqliteFile(directory)) return 0;
    final db = await _open(directory);
    final rows = await db
        .customSelect('SELECT revision FROM catalog_meta WHERE id = 1 LIMIT 1')
        .get();
    if (rows.isEmpty) return 0;
    return rows.single.read<int>('revision');
  }

  Future<ResourceCatalogSnapshot> loadSnapshot(Directory directory) async {
    final migrated = await _migrateLegacyJsonIfNeeded(directory);
    if (migrated != null) return migrated;

    if (!await _hasSqliteFile(directory)) {
      return ResourceCatalogSnapshot();
    }

    final sw = Stopwatch()..start();
    final filePath = File.fromUri(directory.uri.resolve(fileName)).path;
    final result = await Isolate.run(
      () => _readAndDecodeSnapshotFile(filePath),
      debugName: 'resource-catalog-load',
    );
    final snapshot = result?.snapshot ?? ResourceCatalogSnapshot();
    debugPrint(
      '[ResourceCatalogSqlite] load revision=${snapshot.revision} '
      'items=${result?.itemCount ?? 0} in ${sw.elapsedMilliseconds}ms',
    );
    return snapshot;
  }

  /// Reads catalog metadata and lightweight item summaries without reading
  /// item JSON payloads.
  Future<ResourceCatalogMeta> loadMeta(Directory directory) async {
    await _migrateLegacyJsonIfNeeded(directory);
    if (!await _hasSqliteFile(directory)) return ResourceCatalogMeta();
    final db = await _open(directory);
    final (_RawMetaRow? meta, List<ResourceItemSummary> summaries) = await db
        .transaction(() async {
          final metaRows = await db
              .customSelect(
                'SELECT version, revision, default_preset_id, '
                'default_worldbook_ids, character_worldbook_bindings '
                'FROM catalog_meta WHERE id = 1 LIMIT 1',
              )
              .get();
          if (metaRows.isEmpty) {
            return (null, const <ResourceItemSummary>[]);
          }
          final row = metaRows.single;
          final metaRow = (
            version: row.read<int>('version'),
            revision: row.read<int>('revision'),
            defaultPresetId: row.readNullable<String>('default_preset_id'),
            defaultWorldbookIdsJson: row.read<String>('default_worldbook_ids'),
            characterBindingsJson: row.read<String>(
              'character_worldbook_bindings',
            ),
          );
          final itemRows = await db
              .customSelect(
                'SELECT id, kind, name, revision, position FROM catalog_items '
                'ORDER BY kind ASC, position ASC',
              )
              .get();
          final items = [
            for (final item in itemRows)
              (
                id: item.read<String>('id'),
                kind: _kindFromDb(item.read<String>('kind')),
                name: item.read<String>('name'),
                revision: item.read<int>('revision'),
                position: item.read<int>('position'),
              ),
          ];
          return (metaRow, items);
        });
    if (meta == null) return ResourceCatalogMeta();
    return _decodeMetaRow(meta, summaries);
  }

  /// Queries lightweight metadata rows without reading item JSON payloads.
  Future<List<ResourceItemSummary>> listSummaries(
    Directory directory, {
    ResourceKind? kind,
  }) async {
    await _migrateLegacyJsonIfNeeded(directory);
    if (!await _hasSqliteFile(directory)) return const [];
    final db = await _open(directory);
    final rows = kind == null
        ? await db
              .customSelect(
                'SELECT id, kind, name, revision, position FROM catalog_items '
                'ORDER BY kind ASC, position ASC',
              )
              .get()
        : await db
              .customSelect(
                'SELECT id, kind, name, revision, position FROM catalog_items '
                'WHERE kind = ? ORDER BY position ASC',
                variables: [Variable.withString(_kindToDb(kind))],
              )
              .get();
    return [
      for (final row in rows)
        (
          id: row.read<String>('id'),
          kind: _kindFromDb(row.read<String>('kind')),
          name: row.read<String>('name'),
          revision: row.read<int>('revision'),
          position: row.read<int>('position'),
        ),
    ];
  }

  /// Reads and decodes all items of a single [kind] without touching other
  /// kinds' payloads.
  Future<List<CatalogResource>> loadByKind(
    Directory directory,
    ResourceKind kind,
  ) async {
    await _migrateLegacyJsonIfNeeded(directory);
    if (!await _hasSqliteFile(directory)) return const [];
    final db = await _open(directory);
    final rows = await db
        .customSelect(
          'SELECT payload FROM catalog_items WHERE kind = ? '
          'ORDER BY position ASC',
          variables: [Variable.withString(_kindToDb(kind))],
        )
        .get();
    if (rows.isEmpty) return const [];
    final payloads = [for (final row in rows) row.read<String>('payload')];
    final totalBytes = payloads.fold<int>(0, (sum, item) => sum + item.length);
    return runResourceCatalogWork(totalBytes, () {
      return [
        for (final payload in payloads) _decodeSingleItem(kind, payload),
      ];
    });
  }

  /// Reads and decodes a single catalog resource by primary key without
  /// touching any other rows.
  Future<CatalogResource?> readItem(Directory directory, String id) async {
    await _migrateLegacyJsonIfNeeded(directory);
    if (!await _hasSqliteFile(directory)) return null;
    final db = await _open(directory);
    final rows = await db
        .customSelect(
          'SELECT kind, payload FROM catalog_items WHERE id = ? LIMIT 1',
          variables: [Variable.withString(id)],
        )
        .get();
    if (rows.isEmpty) return null;
    final kind = _kindFromDb(rows.single.read<String>('kind'));
    final payload = rows.single.read<String>('payload');
    return runResourceCatalogWork(
      payload.length,
      () => _decodeSingleItem(kind, payload),
    );
  }

  /// Reads and decodes only the requested catalog resources by primary keys in
  /// one decode pass, preserving caller ID order for found items.
  Future<List<CatalogResource>> readItems(
    Directory directory,
    Iterable<String> ids,
  ) async {
    final requested = <String>[];
    final seen = <String>{};
    for (final id in ids) {
      if (seen.add(id)) requested.add(id);
    }
    if (requested.isEmpty) return const [];
    await _migrateLegacyJsonIfNeeded(directory);
    if (!await _hasSqliteFile(directory)) return const [];
    final db = await _open(directory);
    final fetched = <({String id, String kind, String payload})>[];
    const chunkSize = 400;
    for (var offset = 0; offset < requested.length; offset += chunkSize) {
      final end = offset + chunkSize < requested.length
          ? offset + chunkSize
          : requested.length;
      final chunk = requested.sublist(offset, end);
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final rows = await db
          .customSelect(
            'SELECT id, kind, payload FROM catalog_items '
            'WHERE id IN ($placeholders)',
            variables: [for (final id in chunk) Variable.withString(id)],
          )
          .get();
      for (final row in rows) {
        fetched.add((
          id: row.read<String>('id'),
          kind: row.read<String>('kind'),
          payload: row.read<String>('payload'),
        ));
      }
    }
    if (fetched.isEmpty) return const [];
    final totalBytes = fetched.fold<int>(
      0,
      (sum, row) => sum + row.payload.length,
    );
    return runResourceCatalogWork(totalBytes, () {
      final byId = <String, CatalogResource>{};
      for (final row in fetched) {
        final kind = _kindFromDb(row.kind);
        byId[row.id] = _decodeSingleItem(kind, row.payload);
      }
      return [for (final id in requested) ?byId[id]];
    });
  }

  /// Persists only the diff between [current] and [next] plus the metadata row
  /// in one atomic SQLite transaction with CAS on `catalog_meta.revision`.
  Future<void> commitEdit(
    Directory directory,
    ResourceCatalogSnapshot current,
    ResourceCatalogSnapshot next, {
    void Function()? publicationGate,
  }) async {
    final sw = Stopwatch()..start();
    final deletedIds = <String>[];
    final upsertSpecs = <({CatalogResource item, int position})>[];
    final positionUpdates = <({String id, int position})>[];

    for (final kind in ResourceKind.values) {
      final beforeList = current.resources(kind);
      final afterList = next.resources(kind);
      final beforeById = <String, ({CatalogResource item, int position})>{
        for (var i = 0; i < beforeList.length; i++)
          beforeList[i].id: (item: beforeList[i], position: i),
      };
      final afterIds = <String>{};
      for (var i = 0; i < afterList.length; i++) {
        final item = afterList[i];
        afterIds.add(item.id);
        final previous = beforeById[item.id];
        if (previous == null || previous.item != item) {
          upsertSpecs.add((item: item, position: i));
        } else if (previous.position != i) {
          positionUpdates.add((id: item.id, position: i));
        }
      }
      for (final item in beforeList) {
        if (!afterIds.contains(item.id)) {
          deletedIds.add(item.id);
        }
      }
    }

    final encoded = await _encodeDiffRows(next, upsertSpecs);
    final db = await _open(directory);

    await db.transaction(() async {
      final metaRows = await db
          .customSelect('SELECT revision FROM catalog_meta WHERE id = 1 LIMIT 1')
          .get();
      final dbRevision = metaRows.isEmpty
          ? 0
          : metaRows.single.read<int>('revision');
      if (dbRevision != current.revision) {
        throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
      }

      publicationGate?.call();

      await db.batch((batch) {
        for (final id in deletedIds) {
          batch.customStatement('DELETE FROM catalog_items WHERE id = ?', [id]);
        }
        for (final row in encoded.upserts) {
          batch.customStatement(
            'INSERT OR REPLACE INTO catalog_items '
            '(id, kind, name, revision, position, payload) '
            'VALUES (?, ?, ?, ?, ?, ?)',
            [
              row.id,
              row.kind,
              row.name,
              row.revision,
              row.position,
              row.payload,
            ],
          );
        }
        for (final update in positionUpdates) {
          batch.customStatement(
            'UPDATE catalog_items SET position = ? WHERE id = ?',
            [update.position, update.id],
          );
        }
        batch.customStatement(
          'INSERT OR REPLACE INTO catalog_meta '
          '(id, version, revision, default_preset_id, '
          'default_worldbook_ids, character_worldbook_bindings) '
          'VALUES (1, ?, ?, ?, ?, ?)',
          [
            encoded.meta.version,
            encoded.meta.revision,
            encoded.meta.defaultPresetId,
            encoded.meta.defaultWorldbookIdsJson,
            encoded.meta.characterBindingsJson,
          ],
        );
      });

      // Re-verify synchronous lease right before Drift commits the transaction.
      publicationGate?.call();
    });

    debugPrint(
      '[ResourceCatalogSqlite] write rev ${current.revision}->${next.revision} '
      'upserts=${encoded.upserts.length} pos=${positionUpdates.length} '
      'deletes=${deletedIds.length} in ${sw.elapsedMilliseconds}ms',
    );
  }

  /// One-shot standalone read for background workers (e.g. backup export).
  /// Opens a direct sqlite3 connection with busy_timeout and closes it before
  /// returning so no background isolate or file handle is retained.
  static Future<ResourceCatalogSnapshot?> loadSnapshotOnce(
    Directory directory,
  ) async {
    final file = File.fromUri(directory.uri.resolve(fileName));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) {
      throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
    }

    final sw = Stopwatch()..start();
    final result = _readAndDecodeSnapshotFile(file.path);
    if (result == null) return null;
    debugPrint(
      '[ResourceCatalogSqlite] export-read revision=${result.snapshot.revision} '
      'items=${result.itemCount} in ${sw.elapsedMilliseconds}ms',
    );
    return result.snapshot;
  }

  static Future<void> _insertMeta(
    _ResourceCatalogDatabase db,
    _RawMetaRow meta,
  ) => db.customStatement(
    'INSERT OR REPLACE INTO catalog_meta '
    '(id, version, revision, default_preset_id, '
    'default_worldbook_ids, character_worldbook_bindings) '
    'VALUES (1, ?, ?, ?, ?, ?)',
    [
      meta.version,
      meta.revision,
      meta.defaultPresetId,
      meta.defaultWorldbookIdsJson,
      meta.characterBindingsJson,
    ],
  );
}

final class _ResourceCatalogDatabase extends GeneratedDatabase {
  _ResourceCatalogDatabase(super.executor);

  @override
  int get schemaVersion => ResourceCatalogSqliteStore.schemaVersion;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement(
        'CREATE TABLE IF NOT EXISTS catalog_meta ('
        'id INTEGER PRIMARY KEY CHECK (id = 1), '
        'version INTEGER NOT NULL, '
        'revision INTEGER NOT NULL, '
        'default_preset_id TEXT, '
        'default_worldbook_ids TEXT NOT NULL, '
        'character_worldbook_bindings TEXT NOT NULL'
        ')',
      );
      await customStatement(
        'CREATE TABLE IF NOT EXISTS catalog_items ('
        'id TEXT PRIMARY KEY, '
        'kind TEXT NOT NULL, '
        'name TEXT NOT NULL, '
        'revision INTEGER NOT NULL, '
        'position INTEGER NOT NULL, '
        'payload TEXT NOT NULL'
        ')',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_catalog_items_kind_position '
        'ON catalog_items (kind, position)',
      );
    },
    onUpgrade: (_, from, to) async {
      throw const ResourceCatalogException(ResourceCatalogIssue.unsupported);
    },
  );
}

String _kindToDb(ResourceKind kind) => switch (kind) {
  ResourceKind.preset => 'preset',
  ResourceKind.worldbook => 'worldbook',
  ResourceKind.regex => 'regex',
  ResourceKind.quickPhrase => 'quick_phrase',
};

ResourceKind _kindFromDb(String value) => switch (value) {
  'preset' => ResourceKind.preset,
  'worldbook' => ResourceKind.worldbook,
  'regex' => ResourceKind.regex,
  'quick_phrase' => ResourceKind.quickPhrase,
  _ => throw const ResourceCatalogException(ResourceCatalogIssue.corrupt),
};

_RawMetaRow _encodeMetaRow(ResourceCatalogSnapshot snapshot) => (
  version: ResourceCatalogMapper.version,
  revision: snapshot.revision,
  defaultPresetId: snapshot.defaultPresetId,
  defaultWorldbookIdsJson: jsonEncode(snapshot.defaultWorldbookIds),
  characterBindingsJson: jsonEncode(
    ResourceCatalogMapper.encodeCharacterBindings(
      snapshot.characterWorldbookBindings,
    ),
  ),
);

_RawItemRow _encodeItemRow(CatalogResource item, int position) => (
  id: item.id,
  kind: _kindToDb(item.kind),
  name: item.name,
  revision: item.revision,
  position: position,
  payload: jsonEncode(ResourceCatalogMapper.encodeResource(item)),
);

Future<_EncodedCatalogRows> _encodeFullCatalogRows(
  ResourceCatalogSnapshot snapshot,
  int estimatedBytes,
) => runResourceCatalogWork(estimatedBytes, () {
  final items = <_RawItemRow>[];
  for (final kind in ResourceKind.values) {
    final values = snapshot.resources(kind);
    for (var i = 0; i < values.length; i++) {
      items.add(_encodeItemRow(values[i], i));
    }
  }
  return (meta: _encodeMetaRow(snapshot), items: items);
});

Future<_EncodedDiffRows> _encodeDiffRows(
  ResourceCatalogSnapshot next,
  List<({CatalogResource item, int position})> upserts,
) {
  final estimatedSize = ResourceCatalogEdit(
    ResourceCatalogEditKind.append,
    drafts: [for (final u in upserts) u.item],
  ).inputSize;
  return runResourceCatalogWork(estimatedSize, () {
    return (
      meta: _encodeMetaRow(next),
      upserts: [
        for (final entry in upserts) _encodeItemRow(entry.item, entry.position),
      ],
    );
  });
}

CatalogResource _decodeSingleItem(ResourceKind kind, String payload) {
  try {
    final decoded = jsonDecode(payload);
    final resource = ResourceCatalogMapper.decodeResource(kind, decoded);
    ResourceCatalogMapper.validateResource(resource);
    return resource;
  } on ResourceCatalogException catch (error) {
    if (error.issue == ResourceCatalogIssue.invalid) {
      throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
    }
    rethrow;
  } catch (_) {
    throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
  }
}

ResourceCatalogMeta _decodeMetaRow(
  _RawMetaRow meta,
  List<ResourceItemSummary> summaries,
) {
  try {
    if (meta.version < 1 || meta.version > ResourceCatalogMapper.version) {
      throw const ResourceCatalogException(ResourceCatalogIssue.unsupported);
    }
    final defaultWorldbookIds = jsonStrings(
      {'ids': jsonDecode(meta.defaultWorldbookIdsJson)},
      'ids',
    );
    final characterBindings = ResourceCatalogMapper.decodeCharacterBindings(
      jsonDecode(meta.characterBindingsJson),
    );
    return ResourceCatalogMeta(
      revision: meta.revision,
      defaultPresetId: meta.defaultPresetId,
      defaultWorldbookIds: defaultWorldbookIds,
      characterWorldbookBindings: characterBindings,
      summaries: summaries,
    );
  } on ResourceCatalogException catch (error) {
    if (error.issue == ResourceCatalogIssue.invalid) {
      throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
    }
    rethrow;
  } catch (_) {
    throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
  }
}

({ResourceCatalogSnapshot snapshot, int itemCount})? _readAndDecodeSnapshotFile(
  String filePath,
) {
  final db = sqlite.sqlite3.open(filePath);
  try {
    db.execute('PRAGMA busy_timeout = 5000');
    db.execute('BEGIN');
    try {
      final tables = db.select(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' "
        "AND name = 'catalog_meta' LIMIT 1",
      );
      if (tables.isEmpty) {
        db.execute('COMMIT');
        return null;
      }
      final metaRows = db.select(
        'SELECT version, revision, default_preset_id, '
        'default_worldbook_ids, character_worldbook_bindings '
        'FROM catalog_meta WHERE id = 1 LIMIT 1',
      );
      if (metaRows.isEmpty) {
        db.execute('COMMIT');
        return (snapshot: ResourceCatalogSnapshot(), itemCount: 0);
      }
      final row = metaRows.single;
      final meta = (
        version: row['version'] as int,
        revision: row['revision'] as int,
        defaultPresetId: row['default_preset_id'] as String?,
        defaultWorldbookIdsJson: row['default_worldbook_ids'] as String,
        characterBindingsJson: row['character_worldbook_bindings'] as String,
      );
      final itemRows = db.select(
        'SELECT kind, payload FROM catalog_items '
        'ORDER BY kind ASC, position ASC',
      );
      final items = [
        for (final item in itemRows)
          (
            kind: item['kind'] as String,
            payload: item['payload'] as String,
          ),
      ];
      db.execute('COMMIT');
      final snapshot = _decodeSnapshotFromRowsSync(meta, items);
      return (snapshot: snapshot, itemCount: items.length);
    } catch (_) {
      try {
        db.execute('ROLLBACK');
      } catch (_) {
        // Ignore rollback failure when propagating original error.
      }
      rethrow;
    }
  } finally {
    db.close();
  }
}

ResourceCatalogSnapshot _decodeSnapshotFromRowsSync(
  _RawMetaRow meta,
  List<({String kind, String payload})> items,
) {
  try {
    if (meta.version < 1 || meta.version > ResourceCatalogMapper.version) {
      throw const ResourceCatalogException(ResourceCatalogIssue.unsupported);
    }
    final defaultWorldbookIds = jsonStrings(
      {'ids': jsonDecode(meta.defaultWorldbookIdsJson)},
      'ids',
    );
    final characterBindings = ResourceCatalogMapper.decodeCharacterBindings(
      jsonDecode(meta.characterBindingsJson),
    );
    final presets = <Preset>[];
    final worldbooks = <Worldbook>[];
    final regexRules = <RegexRule>[];
    final quickPhrases = <QuickPhrase>[];

    for (final row in items) {
      final kind = _kindFromDb(row.kind);
      final resource = ResourceCatalogMapper.decodeResource(
        kind,
        jsonDecode(row.payload),
      );
      switch (resource) {
        case Preset():
          presets.add(resource);
        case Worldbook():
          worldbooks.add(resource);
        case RegexRule():
          regexRules.add(resource);
        case QuickPhrase():
          quickPhrases.add(resource);
      }
    }

    final snapshot = ResourceCatalogSnapshot(
      revision: meta.revision,
      defaultPresetId: meta.defaultPresetId,
      defaultWorldbookIds: defaultWorldbookIds,
      characterWorldbookBindings: characterBindings,
      presets: presets,
      worldbooks: worldbooks,
      regexRules: regexRules,
      quickPhrases: quickPhrases,
    );
    ResourceCatalogMapper.validate(snapshot);
    return snapshot;
  } on ResourceCatalogException catch (error) {
    if (error.issue == ResourceCatalogIssue.invalid) {
      throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
    }
    rethrow;
  } catch (_) {
    throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
  }
}
