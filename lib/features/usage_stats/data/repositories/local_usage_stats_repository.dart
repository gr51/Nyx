// 将真实请求计数写入共享 SQLite，幂等迁移旧账本并在关闭前排空已接纳写入。
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/core/storage/database_driver_port.dart';
import 'package:nyx/core/storage/drift_database_driver.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/features/usage_stats/data/services/usage_record_codec.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_query.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_report.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_summary.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';

/// 默认连接由本仓库关闭；注入的共享 store 由注入者在排空本仓库后关闭。
final class LocalUsageStatsRepository
    implements UsageStatsRepository, UsageStatsReports, UsageStatsChanges, UsageStatsLifecycle, BackupWriterLifecycleOwner {
  LocalUsageStatsRepository({
    AtomicDocumentFile? document,
    SqliteNamespaceStore? store,
    DatabaseDriverPort driver = const DriftDatabaseDriver(),
  }) : _document = document ?? const AtomicDocumentFile(
         fileName: documentFileName, maxBytes: maxBytes,
       ),
       _store = store ?? driver.openDocumentStore(),
       _ownsStore = store == null;

  static const documentFileName = 'nyx-usage-v1.json';
  static const namespace = 'usage_stats';
  static const maxRecords = UsageRecordCodec.maxRecords;
  static const maxBytes = UsageRecordCodec.legacyMaxBytes;
  static const _migrationKey = 'legacy-json-v1';

  final AtomicDocumentFile _document;
  final SqliteNamespaceStore _store;
  final bool _ownsStore;
  final _pending = <String, UsageRecord>{};
  final _changes = StreamController<void>.broadcast();
  Future<void> _tail = Future<void>.value();
  Future<void>? _closing;
  bool _closeDrained = false;
  bool _pausedForBackup = false;
  bool _retired = false;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _tail.then<T>((_) => action());
    // 单次错误由调用方接收，队列继续服务；失败记录保留原键供 flush 重试。
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  bool get _accepting =>
      _closing == null && !_closeDrained && !_pausedForBackup && !_retired;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> initialize() {
    if (!_accepting) {
      return Future<void>.error(StateError('Usage ledger is paused'));
    }
    return _serialize(_ensureMigrated);
  }

  @override
  Future<void> record(UsageRecord record) {
    if (!_accepting) return Future<void>.error(StateError('Usage ledger is paused'));
    final key = 'request:${_nonce()}';
    // 在目录解析或数据库打开之前同步登记，退出屏障能覆盖冷启动写入。
    _pending[key] = record;
    return _serialize(() async {
      if (!_pending.containsKey(key) || _retired) return;
      await _ensureMigrated();
      if (_retired) return;
      await _persist(key, record);
      _pending.remove(key);
    });
  }

  @override
  Future<UsageSummary> summarize({
    UsagePeriod period = UsagePeriod.all,
    DateTime? now,
  }) {
    // 关闭屏障安装后不再排入查询，避免查询越过排空边界与连接关闭并行。
    if (!_accepting) {
      return Future<UsageSummary>.error(StateError('Usage ledger is paused'));
    }
    return _serialize(() async {
      await _ensureMigrated();
      final rows = await _rows();
      return UsageSummary.aggregate(
        rows.skip(max(0, rows.length - maxRecords)).map(
          (row) => UsageRecordCodec.decode(row.document),
        ),
        period: period,
        now: now ?? DateTime.now(),
      );
    });
  }

  @override
  Future<UsageReport> report(UsageQuery query, {DateTime? now}) {
    if (!_accepting) {
      return Future<UsageReport>.error(StateError('Usage ledger is paused'));
    }
    return _serialize(() async {
      await _ensureMigrated();
      final rows = await _rows();
      return UsageReport.aggregate(
        rows.skip(max(0, rows.length - maxRecords)).map(
          (row) => UsageRecordCodec.decode(row.document),
        ),
        query: query,
        now: now ?? DateTime.now(),
      );
    });
  }

  /// 调用方先停止生产者；失败写入以首次登记的键重试，回执丢失也不重复计数。
  @override
  Future<void> flush() {
    final closing = _closing;
    if (closing != null) return closing;
    if (_closeDrained || _retired) return Future<void>.value();
    return _serialize(() async {
      if (_pending.isEmpty) return;
      await _ensureMigrated();
      await _retryPending();
    });
  }

  Future<void> _retryPending() async {
    Object? firstError;
    StackTrace? firstStack;
    for (final entry in _pending.entries.toList(growable: false)) {
      try {
        await _persist(entry.key, entry.value);
        _pending.remove(entry.key);
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }

  Future<void> _ensureMigrated() async {
    if (_validMigration(await _store.read(namespace, _migrationKey))) return;
    await _document.exclusive(() async {
      // 标记与所有旧行在同一个命名空间事务发布；提交后永不再合并 JSON。
      for (var attempt = 0; attempt < 4; attempt++) {
        final current = await _store.readNamespace(namespace);
        final marker = current.where((row) => row.key == _migrationKey);
        if (marker.isNotEmpty && _validMigration(marker.single)) return;
        if (current.isNotEmpty) {
          throw const FormatException('Usage ledger migration marker is missing');
        }
        final records = UsageRecordCodec.decodeLegacy(await _document.read());
        final stamp = DateTime.now().toUtc();
        final replacement = <SqliteRecord>[
          SqliteRecord(
            namespace: namespace, key: _migrationKey, revision: 1,
            document: const {'version': 1, 'source': documentFileName},
            updatedAt: stamp,
          ),
          for (var index = 0; index < records.length; index++)
            SqliteRecord(
              namespace: namespace,
              key: 'legacy:${index.toString().padLeft(5, '0')}',
              document: UsageRecordCodec.encode(records[index]),
              revision: 1, updatedAt: stamp,
            ),
        ];
        try {
          await _store.replaceNamespace(
            namespace, replacement, expectedRecords: current,
          );
          if (records.isNotEmpty) _changes.add(null);
          return;
        } on SqliteStoreException catch (error) {
          if (error.issue != SqliteStoreIssue.conflict || attempt == 3) rethrow;
        }
      }
    });
  }

  bool _validMigration(SqliteRecord? row) {
    if (row == null) return false;
    final document = strictObject(row.document, const {'version', 'source'});
    if (document['version'] is! int || document['version'] != 1 ||
        document['source'] != documentFileName) {
      throw const FormatException('Unsupported usage ledger migration');
    }
    return true;
  }

  Future<void> _persist(String key, UsageRecord record) async {
    final document = UsageRecordCodec.encode(record);
    final existing = await _store.read(namespace, key);
    var changed = false;
    if (existing == null) {
      await _store.write(namespace: namespace, key: key, document: document);
      changed = true;
    } else if (jsonEncode(existing.document) != jsonEncode(document)) {
      throw const FormatException('Usage record identity conflict');
    }
    try {
      final rows = await _rows();
      for (final old in rows.take(max(0, rows.length - maxRecords))) {
        try {
          await _store.delete(
            namespace: namespace, key: old.key, expectedRevision: old.revision,
          );
          changed = true;
        } on SqliteStoreException catch (error) {
          // 另一个写入者可能已经裁剪同一旧行；其它冲突保留给 flush 重试。
          if (error.issue != SqliteStoreIssue.conflict ||
              await _store.read(namespace, old.key) != null) {
            rethrow;
          }
        }
      }
    } finally {
      if (changed) _changes.add(null);
    }
  }

  Future<List<SqliteRecord>> _rows() async {
    final snapshot = await _store.readNamespace(namespace);
    final marker = snapshot.where((row) => row.key == _migrationKey);
    if (marker.length != 1 || !_validMigration(marker.single)) {
      throw const FormatException('Usage ledger migration marker is missing');
    }
    final stamps = <String, DateTime>{};
    final rows = <SqliteRecord>[];
    for (final row in snapshot) {
      if (row.key == _migrationKey) continue;
      if (!row.key.startsWith('legacy:') && !row.key.startsWith('request:')) {
        throw const FormatException('Unexpected usage record key');
      }
      stamps[row.key] = UsageRecordCodec.decode(row.document).timestamp;
      rows.add(row);
    }
    rows.sort((a, b) {
      final time = stamps[a.key]!.compareTo(stamps[b.key]!);
      if (time != 0) return time;
      final receipt = a.updatedAt.compareTo(b.updatedAt);
      return receipt == 0 ? a.key.compareTo(b.key) : receipt;
    });
    return rows;
  }

  @override
  void pauseForBackup() {
    if (_retired || _closeDrained) return;
    _pausedForBackup = true;
  }

  @override
  Future<void> drainForBackup() {
    if (_retired || _closeDrained) return _tail;
    // 这一步排在所有已接纳操作之后；汇总只读，不会在冻结边界替旧代写入。
    return _serialize(() async {
      if (_pending.isEmpty) return;
      await _ensureMigrated();
      await _retryPending();
    });
  }

  @override
  Future<void> resumeAfterBackup() async {
    if (_retired || _closing != null || _closeDrained || !_pausedForBackup) return;
    _pausedForBackup = false;
    // 冻结期间的变更可能触发被拒绝的读取；恢复后让当前订阅者重新查询。
    _changes.add(null);
  }

  @override
  void retireAfterRestore() {
    _pausedForBackup = true;
    _retired = true;
  }

  /// 封闭准入并排空已接纳的操作；连接关闭失败后只重试关闭。
  @override
  Future<void> close() {
    final active = _closing;
    if (active != null) return active;
    final completion = Completer<void>();
    _closing = completion.future;
    Future<void>.sync(_close).then<void>((_) {
      completion.complete();
    }, onError: (Object error, StackTrace stack) {
      _closing = null;
      completion.completeError(error, stack);
    });
    return completion.future;
  }

  Future<void> _close() async {
    if (!_closeDrained) {
      await _serialize(() async {
        // 退役代只排空已接纳的 Future，不再把旧代待写入发布到恢复后的存储。
        if (_retired) return;
        await _ensureMigrated();
        await _retryPending();
      });
      // 底层一旦开始关闭就拒绝读取；后续重试不能再次迁移或开放准入。
      _closeDrained = true;
      await _changes.close();
    }
    if (_ownsStore) await _store.close();
  }

  static String _nonce() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }
}
