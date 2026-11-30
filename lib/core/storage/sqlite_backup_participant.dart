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

  Future<List<SqliteRecord>> _readStage(Directory root) async {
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
      validateDocument(record);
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
