// 用独立 Drift SQLite 库按会话保存片段与 Float32 向量 BLOB，记录模型、维度和重建标记。
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/memory_vector_chunk.dart';
import '../../domain/repositories/memory_vector_repository.dart';
import '../services/memory_vector_codec.dart';

/// 向量是可由会话消息与摘要重新计算的派生数据，单独成库，不进入备份分区。
final class SqliteMemoryVectorRepository
    implements MemoryVectorRepository, MemoryVectorSourcePurge {
  SqliteMemoryVectorRepository({
    Future<Directory> Function() documentsDirectory =
        getApplicationDocumentsDirectory,
    String fileName = defaultFileName,
  }) : _openExecutor = (() async {
         final root = await documentsDirectory();
         return NativeDatabase.createInBackground(
           File.fromUri(root.uri.resolve(fileName)),
           setup: (database) {
             database.execute('PRAGMA busy_timeout = 5000');
             database.execute('PRAGMA journal_mode = WAL');
           },
         );
       });

  /// 测试直接注入执行器，例如 `NativeDatabase.memory()`。
  SqliteMemoryVectorRepository.withExecutor(QueryExecutor executor)
    : _openExecutor = (() async => executor);

  static const defaultFileName = 'nyx-memory-vectors-v1.sqlite';
  final Future<QueryExecutor> Function() _openExecutor;
  Future<_VectorDatabase>? _opening;
  bool _closed = false;

  Future<_VectorDatabase> _db() {
    if (_closed) {
      return Future.error(StateError('Memory vector store is closed'));
    }
    final opening = _opening ??= _openExecutor().then(_VectorDatabase.new);
    // 打开失败时允许下次重试，例如测试环境缺少平台插件。
    return opening.catchError((Object error) {
      if (identical(_opening, opening)) _opening = null;
      throw error;
    });
  }

  @override
  Future<MemoryVectorIndexState?> loadState(String sessionId) async {
    final db = await _db();
    return _state(db, sessionId);
  }

  static Future<MemoryVectorIndexState?> _state(
    _VectorDatabase db,
    String sessionId,
  ) async {
    final rows = await db
        .customSelect(
          'SELECT model, dims, needs_rebuild, epoch FROM memory_vector_index '
          'WHERE session_id = ? LIMIT 1',
          variables: [Variable.withString(sessionId)],
        )
        .get();
    if (rows.isEmpty) return null;
    final row = rows.single;
    return MemoryVectorIndexState(
      model: row.read<String>('model'),
      dims: row.read<int>('dims'),
      needsRebuild: row.read<int>('needs_rebuild') != 0,
      epoch: row.read<int>('epoch'),
    );
  }

  @override
  Future<Map<String, String>> loadHashes(String sessionId) async {
    final db = await _db();
    final rows = await db
        .customSelect(
          'SELECT chunk_id, content_hash FROM memory_vector_chunks '
          'WHERE session_id = ?',
          variables: [Variable.withString(sessionId)],
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('chunk_id'): row.read<String>('content_hash'),
    };
  }

  @override
  Future<List<MemoryVectorRecord>> loadVectors(
    String sessionId, {
    required String model,
    required int dims,
  }) async {
    final db = await _db();
    final rows = await db
        .customSelect(
          'SELECT chunk_id, source_id, source_kind, source_order, speaker, '
          'content, content_hash, vector FROM memory_vector_chunks '
          'WHERE session_id = ? AND model = ? AND dims = ? '
          'ORDER BY source_order ASC, chunk_id ASC',
          variables: [
            Variable.withString(sessionId),
            Variable.withString(model),
            Variable.withInt(dims),
          ],
        )
        .get();
    final result = <MemoryVectorRecord>[];
    for (final row in rows) {
      final vector = MemoryVectorCodec.decode(
        row.read<Uint8List>('vector'),
        dims,
      );
      final kind = MemorySourceKind.values
          .where((value) => value.name == row.read<String>('source_kind'))
          .firstOrNull;
      // 损坏的单行跳过，其余仍可检索。
      if (vector == null || kind == null) continue;
      result.add(
        MemoryVectorRecord(
          chunk: MemoryChunk(
            id: row.read<String>('chunk_id'),
            text: row.read<String>('content'),
            hash: row.read<String>('content_hash'),
            source: MemorySource(
              id: row.read<String>('source_id'),
              kind: kind,
              text: '',
              order: row.read<int>('source_order'),
              speaker: row.read<String>('speaker'),
            ),
          ),
          model: model,
          vector: vector,
        ),
      );
    }
    return result;
  }

  @override
  Future<MemoryVectorIndexState> reset(
    String sessionId, {
    required String model,
  }) async {
    final db = await _db();
    return db.transaction(() async {
      final previous = await _state(db, sessionId);
      final epoch = (previous?.epoch ?? 0) + 1;
      await db.customStatement(
        'DELETE FROM memory_vector_chunks WHERE session_id = ?',
        [sessionId],
      );
      await db.customStatement(
        'INSERT INTO memory_vector_index '
        '(session_id, model, dims, needs_rebuild, epoch) VALUES (?, ?, 0, 1, ?) '
        'ON CONFLICT(session_id) DO UPDATE SET model = excluded.model, '
        'dims = 0, needs_rebuild = 1, epoch = excluded.epoch',
        [sessionId, model, epoch],
      );
      return MemoryVectorIndexState(
        model: model,
        dims: 0,
        needsRebuild: true,
        epoch: epoch,
      );
    });
  }

  @override
  Future<void> upsert(
    String sessionId,
    List<MemoryVectorRecord> records,
  ) async {
    if (records.isEmpty) return;
    final db = await _db();
    await db.transaction(() async {
      final state = await _state(db, sessionId);
      if (state == null) throw const MemoryVectorDimensionMismatch();
      var dims = state.dims;
      for (final record in records) {
        if (record.model != state.model || record.dims == 0) {
          throw const MemoryVectorDimensionMismatch();
        }
        if (dims == 0) {
          dims = record.dims;
          await db.customStatement(
            'UPDATE memory_vector_index SET dims = ? WHERE session_id = ?',
            [dims, sessionId],
          );
        } else if (record.dims != dims) {
          throw const MemoryVectorDimensionMismatch();
        }
        final chunk = record.chunk;
        await db.customStatement(
          'INSERT OR REPLACE INTO memory_vector_chunks '
          '(session_id, chunk_id, source_id, source_kind, source_order, speaker, '
          'content, content_hash, model, dims, vector) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            sessionId,
            chunk.id,
            chunk.source.id,
            chunk.source.kind.name,
            chunk.source.order,
            chunk.source.speaker,
            chunk.text,
            chunk.hash,
            record.model,
            record.dims,
            MemoryVectorCodec.encode(record.vector),
          ],
        );
      }
    });
  }

  @override
  Future<void> finish(
    String sessionId, {
    required Set<String> removed,
    required int epoch,
  }) async {
    final db = await _db();
    await db.transaction(() async {
      final state = await _state(db, sessionId);
      if (state == null || state.epoch != epoch) return;
      for (final id in removed) {
        await db.customStatement(
          'DELETE FROM memory_vector_chunks WHERE session_id = ? AND chunk_id = ?',
          [sessionId, id],
        );
      }
      await db.customStatement(
        'UPDATE memory_vector_index SET needs_rebuild = 0 '
        'WHERE session_id = ? AND epoch = ?',
        [sessionId, epoch],
      );
    });
  }

  @override
  Future<void> markStale(String sessionId) async {
    final db = await _db();
    await db.customStatement(
      'UPDATE memory_vector_index SET needs_rebuild = 1, epoch = epoch + 1 '
      'WHERE session_id = ?',
      [sessionId],
    );
  }

  @override
  Future<void> deleteSession(String sessionId) async {
    final db = await _db();
    await db.transaction(() async {
      await db.customStatement(
        'DELETE FROM memory_vector_chunks WHERE session_id = ?',
        [sessionId],
      );
      await db.customStatement(
        'DELETE FROM memory_vector_index WHERE session_id = ?',
        [sessionId],
      );
    });
  }

  @override
  Future<void> deleteBySourcePrefix(String sourceIdPrefix) async {
    if (sourceIdPrefix.isEmpty) return;
    final db = await _db();
    final escaped = sourceIdPrefix
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    await db.customStatement(
      r"DELETE FROM memory_vector_chunks WHERE source_id LIKE ? ESCAPE '\'",
      ['$escaped%'],
    );
  }

  @override
  Future<void> deleteBySourceId(String sourceId) async {
    if (sourceId.isEmpty) return;
    final db = await _db();
    await db.customStatement(
      'DELETE FROM memory_vector_chunks WHERE source_id = ?',
      [sourceId],
    );
  }

  @override
  Future<void> markAllStale() async {
    final db = await _db();
    await db.customStatement(
      'UPDATE memory_vector_index SET needs_rebuild = 1, epoch = epoch + 1',
    );
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final opening = _opening;
    _opening = null;
    if (opening == null) return;
    try {
      await (await opening).close();
    } catch (_) {
      // 未成功打开的连接无需关闭。
    }
  }
}

final class _VectorDatabase extends GeneratedDatabase {
  _VectorDatabase(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement(
        'CREATE TABLE memory_vector_index ('
        'session_id TEXT NOT NULL PRIMARY KEY, '
        'model TEXT NOT NULL, '
        'dims INTEGER NOT NULL, '
        'needs_rebuild INTEGER NOT NULL, '
        'epoch INTEGER NOT NULL)',
      );
      await customStatement(
        'CREATE TABLE memory_vector_chunks ('
        'session_id TEXT NOT NULL, '
        'chunk_id TEXT NOT NULL, '
        'source_id TEXT NOT NULL, '
        'source_kind TEXT NOT NULL, '
        'source_order INTEGER NOT NULL, '
        'speaker TEXT NOT NULL, '
        'content TEXT NOT NULL, '
        'content_hash TEXT NOT NULL, '
        'model TEXT NOT NULL, '
        'dims INTEGER NOT NULL, '
        'vector BLOB NOT NULL, '
        'PRIMARY KEY (session_id, chunk_id))',
      );
      await customStatement(
        'CREATE INDEX memory_vector_chunks_model '
        'ON memory_vector_chunks (session_id, model, dims)',
      );
    },
    onUpgrade: (_, from, to) async {
      throw StateError('Unsupported memory vector schema $from -> $to');
    },
  );
}
