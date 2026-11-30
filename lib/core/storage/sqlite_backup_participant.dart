// 将 SQLite 命名空间导出为严格版本快照，并以事务替换和保留快照实现分区回滚。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'backup_failure.dart';
import 'backup_section_participant.dart';
import 'backup_usage.dart';
import 'file_backup_participant.dart';
import 'sqlite_document_store.dart';
import 'strict_json.dart';

/// 每条会话文档单独存档，不复制数据库文件或其他命名空间。
abstract class SqliteBackupParticipant implements BackupSectionParticipant {
  SqliteBackupParticipant(this.store);

  final SqliteNamespaceStore store;
  String get namespace;
  static const _maxRecords = 30000;
  static const _maxFileBytes = SqliteDocumentStore.maxDocumentBytes + 4096;
  static const _maxTotalBytes = 1024 * 1024 * 1024 - 16 * 1024 * 1024;

  void validateDocument(SqliteRecord record);

  String _fileName(String key) => '${sha256.convert(utf8.encode(key))}.json';

  List<int> _encode(SqliteRecord record) => utf8.encode(
    jsonEncode({
      'format': 'nyx-sqlite-section',
      'version': 1,
      'namespace': record.namespace,
      'key': record.key,
      'revision': record.revision,
      'updatedAt': record.updatedAt.toUtc().toIso8601String(),
      'document': record.document,
    }),
  );

  void _checkRecord(SqliteRecord record) {
    checkSqliteKey(record.key);
    checkSqliteDocument(record.document);
    if (record.namespace != namespace || record.revision < 1) {
      throw const FormatException('备份文档身份或修订号无效');
    }
  }

  @override
  Future<BackupCollection> collect(Directory sectionRoot) async {
    final records = await store.readNamespace(namespace);
    final files = <BackupStagedFile>[];
    var skipped = 0;
    var total = 0;
    await sectionRoot.create(recursive: true);
    for (final record in records) {
      try {
        _checkRecord(record);
        validateDocument(record);
      } on FormatException {
        skipped++;
        continue;
      } on ArgumentError {
        skipped++;
        continue;
      } on SqliteStoreException catch (error) {
        if (error.issue != SqliteStoreIssue.invalidInput) rethrow;
        skipped++;
        continue;
      }
      final bytes = _encode(record);
      total += bytes.length;
      _checkLimits(files.length + 1, bytes.length, total);
      final name = _fileName(record.key);
      await File('${sectionRoot.path}/$name').writeAsBytes(bytes, flush: true);
      files.add(BackupStagedFile(relativePath: name, byteCount: bytes.length));
    }
    return BackupCollection(files: files, skippedEntries: skipped);
  }

  Future<List<SqliteRecord>> _readStage(
    Directory root, {
    bool validateBusiness = true,
  }) async {
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
    final records = <SqliteRecord>[];
    final keys = <String>{};
    var total = 0;
    await for (final entity in root.list(followLinks: false)) {
      if (await FileSystemEntity.type(entity.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      final size = await File(entity.path).length();
      total += size;
      _checkLimits(records.length + 1, size, total);
      final bytes = await readBackupFile(File(entity.path), _maxFileBytes);
      final raw = strictObject(
        decodeStrictJson(bytes, maxBytes: _maxFileBytes, maxDepth: 128),
        {
          'format',
          'version',
          'namespace',
          'key',
          'revision',
          'updatedAt',
          'document',
        },
      );
      if (raw['format'] != 'nyx-sqlite-section' ||
          raw['version'] is! int ||
          raw['version'] != 1 ||
          raw['namespace'] != namespace ||
          raw['key'] is! String ||
          raw['revision'] is! int ||
          raw['updatedAt'] is! String ||
          raw['document'] is! Map<String, Object?>) {
        throw const FormatException('备份分区文档格式无效');
      }
      final stamp = raw['updatedAt'] as String;
      final updatedAt = DateTime.tryParse(stamp);
      if (updatedAt == null ||
          !updatedAt.isUtc ||
          updatedAt.toIso8601String() != stamp) {
        throw const FormatException('备份文档时间无效');
      }
      final record = SqliteRecord(
        namespace: namespace,
        key: raw['key'] as String,
        document: raw['document'] as Map<String, Object?>,
        revision: raw['revision'] as int,
        updatedAt: updatedAt,
      );
      _checkRecord(record);
      if (!keys.add(record.key) ||
          entity.uri.pathSegments.last != _fileName(record.key)) {
        throw const FormatException('备份文档重复或文件名与身份不匹配');
      }
      if (validateBusiness) validateDocument(record);
      records.add(record);
    }
    return List.unmodifiable(records);
  }

  static void _checkLimits(int records, int size, int total) {
    if (records > _maxRecords ||
        size > _maxFileBytes ||
        total > _maxTotalBytes) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
  }

  @override
  Future<void> validate(Directory sectionRoot) async {
    await _readStage(sectionRoot);
  }

  @override
  Future<BackupCommit> publish(
    Directory sectionRoot,
    Directory rollbackRoot,
  ) async {
    // 先验证整份输入，再保存旧快照，最后以一个 SQLite 事务替换整分区。
    final incoming = await _readStage(sectionRoot);
    final previous = await store.readNamespace(namespace);
    final previousKeys = <String>{};
    await rollbackRoot.create(recursive: true);
    for (final record in previous) {
      // 旧快照必须能写回存储，但不要求符合当前版本的业务导入规则。
      _checkRecord(record);
      if (!previousKeys.add(record.key)) {
        throw const FormatException('回滚快照含重复文档');
      }
      await File('${rollbackRoot.path}/${_fileName(record.key)}')
          .writeAsBytes(_encode(record), flush: true);
    }
    await store.replaceNamespace(
      namespace,
      incoming,
      expectedRecords: previous,
    );
    return _SqliteBackupCommit(store, namespace, previous, incoming);
  }

  /// 旧新快照整体准备完成后，才允许原子发布分区和事务身份。
  Future<BackupCommit> publishRecoverable(
    Directory sectionRoot,
    Directory rollbackRoot,
    String transactionId,
  ) async {
    final recoverable = _recoverableStore;
    _checkRecoveryIdentity(transactionId);
    final incoming = await _readStage(sectionRoot);
    final rootType = await FileSystemEntity.type(
      rollbackRoot.path,
      followLinks: false,
    );
    if (rootType == FileSystemEntityType.notFound) {
      await rollbackRoot.create(recursive: true);
    } else if (rootType != FileSystemEntityType.directory) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
    final ready = Directory('${rollbackRoot.path}/sqlite-recovery.ready');
    final readyType = await FileSystemEntity.type(ready.path, followLinks: false);
    late final ({List<SqliteRecord> previous, List<SqliteRecord> incoming}) snapshots;
    if (readyType == FileSystemEntityType.directory) {
      snapshots = await _readRecoverySnapshots(ready, transactionId);
      if (jsonEncode(_snapshotSummary(incoming)) !=
          jsonEncode(_snapshotSummary(snapshots.incoming))) {
        throw const FormatException('恢复事务的新快照与已准备内容不一致');
      }
    } else {
      if (readyType != FileSystemEntityType.notFound) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      await _requireUnpublishedRecovery(recoverable);
      final preparing = Directory(
        '${rollbackRoot.path}/sqlite-recovery.preparing',
      );
      if (await FileSystemEntity.type(preparing.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const FormatException('恢复快照尚未完整准备');
      }
      final previous = await store.readNamespace(namespace);
      // 两份快照使用相同的存储校验、数量及字节预算；旧数据不套新版业务规则。
      final previousSummary = _snapshotSummary(previous);
      final incomingSummary = _snapshotSummary(incoming);
      await preparing.create();
      await _writeRecoverySnapshot(
        Directory('${preparing.path}/previous'),
        previous,
      );
      await _writeRecoverySnapshot(
        Directory('${preparing.path}/incoming'),
        incoming,
      );
      await File('${preparing.path}/manifest.json').writeAsBytes(
        utf8.encode(jsonEncode({
          'format': 'nyx-sqlite-recovery',
          'version': 1,
          'namespace': namespace,
          'transactionId': transactionId,
          'previous': previousSummary,
          'incoming': incomingSummary,
        })),
        flush: true,
      );
      // 对落盘内容按恢复时相同的路径回读校验，再用目录 rename 发布完成标识。
      snapshots = await _readRecoverySnapshots(preparing, transactionId);
      if (await FileSystemEntity.type(ready.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const FormatException('恢复快照完成位置已被占用');
      }
      await preparing.rename(ready.path);
    }
    final commit = _SqliteRecoverableBackupCommit(
      this,
      sectionRoot,
      rollbackRoot,
      transactionId,
    );
    try {
      await recoverable.publishRestoreNamespace(
        namespace,
        transactionId,
        snapshots.incoming,
        expectedRecords: snapshots.previous,
      );
    } catch (error, stackTrace) {
      // 回执丢失也按持久标记撤销；失败时保留可重放句柄及完整磁盘快照。
      try {
        await commit.rollback();
      } catch (_) {
        throw BackupCommitFailure(commit);
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
    return commit;
  }

  /// 未完成准备的目录从未获得发布资格；完成后的快照必须完整通过校验。
  Future<void> recoverRollback(
    Directory sectionRoot,
    Directory rollbackRoot,
    String transactionId,
  ) async {
    final recoverable = _recoverableStore;
    _checkRecoveryIdentity(transactionId);
    final rootType = await FileSystemEntity.type(
      rollbackRoot.path,
      followLinks: false,
    );
    if (rootType == FileSystemEntityType.notFound) {
      await _requireUnpublishedRecovery(recoverable);
      return;
    }
    if (rootType != FileSystemEntityType.directory) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
    final ready = Directory('${rollbackRoot.path}/sqlite-recovery.ready');
    final readyType = await FileSystemEntity.type(ready.path, followLinks: false);
    if (readyType == FileSystemEntityType.notFound) {
      await _requireUnpublishedRecovery(recoverable);
      return;
    }
    if (readyType != FileSystemEntityType.directory) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
    // 新快照同样保存在 ready 中，恢复不依赖原始 sectionRoot 仍然存在。
    final snapshots = await _readRecoverySnapshots(ready, transactionId);
    await recoverable.rollbackRestoreNamespace(
      namespace,
      transactionId,
      snapshots.previous,
      expectedRecords: snapshots.incoming,
    );
    // 快照留给事务所有者在所有分区完成恢复后统一清理。
  }

  Future<void> finalizeRecovery(String transactionId) async {
    final recoverable = _recoverableStore;
    _checkRecoveryIdentity(transactionId);
    await recoverable.forgetRestoreNamespace(namespace, transactionId);
  }

  SqliteRecoverableNamespaceStore get _recoverableStore {
    final value = store;
    if (value is! SqliteRecoverableNamespaceStore) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'SQLite 存储不支持持久恢复事务',
      );
    }
    return value;
  }

  void _checkRecoveryIdentity(String transactionId) {
    checkSqliteNamespace(namespace);
    checkSqliteKey(transactionId);
  }

  Future<void> _requireUnpublishedRecovery(
    SqliteRecoverableNamespaceStore recoverable,
  ) async {
    if (await recoverable.restoreNamespaceTransaction(namespace) != null) {
      throw const SqliteStoreException(
        SqliteStoreIssue.conflict,
        'SQLite 分区已有发布标记，但完整恢复快照缺失',
      );
    }
  }

  Map<String, Object> _snapshotSummary(List<SqliteRecord> records) {
    final keys = <String>{};
    final digests = <String, String>{};
    var total = 0;
    for (final record in records) {
      _checkRecord(record);
      if (!keys.add(record.key)) {
        throw const FormatException('恢复快照含重复文档');
      }
      final bytes = _encode(record);
      total += bytes.length;
      _checkLimits(keys.length, bytes.length, total);
      digests[record.key] = sha256.convert(bytes).toString();
    }
    final sortedKeys = keys.toList()..sort();
    return {
      'count': records.length,
      'byteCount': total,
      'digest': sha256.convert(utf8.encode(jsonEncode([
        for (final key in sortedKeys) [key, digests[key]],
      ]))).toString(),
    };
  }

  Future<void> _writeRecoverySnapshot(
    Directory root,
    List<SqliteRecord> records,
  ) async {
    await root.create();
    var total = 0;
    var count = 0;
    for (final record in records) {
      _checkRecord(record);
      final bytes = _encode(record);
      total += bytes.length;
      _checkLimits(++count, bytes.length, total);
      await File('${root.path}/${_fileName(record.key)}').writeAsBytes(
        bytes,
        flush: true,
      );
    }
  }

  Future<({List<SqliteRecord> previous, List<SqliteRecord> incoming})>
  _readRecoverySnapshots(Directory root, String transactionId) async {
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
    final expected = <String, FileSystemEntityType>{
      'manifest.json': FileSystemEntityType.file,
      'previous': FileSystemEntityType.directory,
      'incoming': FileSystemEntityType.directory,
    };
    final found = <String>{};
    await for (final entry in root.list(followLinks: false)) {
      final name = entry.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
      if (!expected.containsKey(name) ||
          !found.add(name) ||
          await FileSystemEntity.type(entry.path, followLinks: false) !=
              expected[name]) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
    }
    if (found.length != expected.length) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
    const manifestLimit = 4096;
    final manifest = strictObject(
      decodeStrictJson(
        await readBackupFile(
          File('${root.path}/manifest.json'),
          manifestLimit,
        ),
        maxBytes: manifestLimit,
      ),
      {'format', 'version', 'namespace', 'transactionId', 'previous', 'incoming'},
    );
    if (manifest['format'] != 'nyx-sqlite-recovery' ||
        manifest['version'] is! int ||
        manifest['version'] != 1 ||
        manifest['namespace'] != namespace ||
        manifest['transactionId'] != transactionId) {
      throw const FormatException('恢复快照格式或事务身份无效');
    }
    final previous = await _readStage(
      Directory('${root.path}/previous'),
      validateBusiness: false,
    );
    final incoming = await _readStage(
      Directory('${root.path}/incoming'),
      validateBusiness: false,
    );
    for (final entry in {'previous': previous, 'incoming': incoming}.entries) {
      final summary = strictObject(
        manifest[entry.key],
        {'count', 'byteCount', 'digest'},
      );
      final actual = _snapshotSummary(entry.value);
      if (summary['count'] is! int ||
          summary['byteCount'] is! int ||
          summary['digest'] is! String ||
          summary['count'] != actual['count'] ||
          summary['byteCount'] != actual['byteCount'] ||
          summary['digest'] != actual['digest']) {
        throw const FormatException('恢复快照完整性校验失败');
      }
    }
    return (previous: previous, incoming: incoming);
  }

  @override
  Future<BackupSectionUsage> measure() async {
    var entries = 0;
    var bytes = 0;
    for (final record in await store.readNamespace(namespace)) {
      try {
        _checkRecord(record);
        validateDocument(record);
      } on FormatException {
        continue;
      } on ArgumentError {
        continue;
      } on SqliteStoreException catch (error) {
        if (error.issue != SqliteStoreIssue.invalidInput) rethrow;
        continue;
      }
      final size = _encode(record).length;
      bytes += size;
      _checkLimits(++entries, size, bytes);
    }
    return BackupSectionUsage(
      section: section,
      entryCount: entries,
      byteCount: bytes,
    );
  }
}

final class _SqliteRecoverableBackupCommit implements BackupCommit {
  _SqliteRecoverableBackupCommit(
    this.participant,
    this.sectionRoot,
    this.rollbackRoot,
    this.transactionId,
  );

  final SqliteBackupParticipant participant;
  final Directory sectionRoot;
  final Directory rollbackRoot;
  final String transactionId;
  Future<void> _pending = Future<void>.value();
  bool _rollbackStarted = false;
  bool _commitStarted = false;
  bool _finished = false;

  Future<void> _serialize(Future<void> Function() action) {
    final operation = _pending.then((_) => action());
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  @override
  Future<void> rollback() => _serialize(_rollback);

  Future<void> _rollback() async {
    if (_commitStarted) throw StateError('SQLite recovery is committed');
    if (_finished) return;
    _rollbackStarted = true;
    await participant.recoverRollback(
      sectionRoot,
      rollbackRoot,
      transactionId,
    );
    _finished = true;
  }

  @override
  Future<void> finalizeCommit() => _serialize(() async {
    // 回滚已启动时只能完成回滚；失败后仍可重试，不能转而忘记数据库标记。
    if (_rollbackStarted) {
      await _rollback();
      return;
    }
    if (_finished) return;
    _commitStarted = true;
    await participant.finalizeRecovery(transactionId);
    _finished = true;
  });
}

final class _SqliteBackupCommit implements BackupCommit {
  _SqliteBackupCommit(
    this.store,
    this.namespace,
    List<SqliteRecord> previous,
    List<SqliteRecord> published,
  ) : _snapshots = (previous: previous, published: published);

  final SqliteNamespaceStore store;
  final String namespace;
  ({List<SqliteRecord> previous, List<SqliteRecord> published})? _snapshots;
  Future<void>? _rollbackAttempt;
  bool _rollingBack = false;

  @override
  Future<void> rollback() {
    final snapshots = _snapshots;
    if (snapshots == null || _rollingBack) {
      return _rollbackAttempt ?? Future<void>.value();
    }
    _rollingBack = true;
    return _rollbackAttempt = _rollback(snapshots.previous, snapshots.published)
        .whenComplete(() {
          _rollingBack = false;
        });
  }

  Future<void> _rollback(
    List<SqliteRecord> previous,
    List<SqliteRecord> published,
  ) async {
    // 发现恢复后的额外写入时保留回滚句柄，不能覆盖其他调用方的新数据。
    await store.replaceNamespace(
      namespace,
      previous,
      expectedRecords: published,
    );
    _snapshots = null;
  }

  @override
  Future<void> finalizeCommit() {
    // 等待回滚结果；失败时保留快照，仍可显式重试回滚。
    final rollbackAttempt = _rollbackAttempt;
    if (rollbackAttempt != null) return rollbackAttempt;
    _snapshots = null;
    return Future<void>.value();
  }
}
