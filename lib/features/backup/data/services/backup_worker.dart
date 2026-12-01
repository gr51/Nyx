// 在后台隔离区枚举分区、生成快照、统计占用并维护恢复发布事务。
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/native.dart' show SqliteException;
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:flutter/services.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/database_driver_port.dart';
import 'package:nyx/core/storage/drift_database_driver.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/core/storage/sqlite_backup_participant.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/core/storage/sqlite_driver_store.dart';
import 'package:nyx/core/storage/sqlite_snapshot_capability.dart';
import 'package:nyx/data/storage/app_storage_registry.dart';
import 'package:nyx/features/model_settings/data/services/model_backup_participant.dart';

import '../../domain/backup_failure.dart';
import '../../domain/backup_manifest.dart';
import '../../domain/backup_section.dart';
import '../../domain/backup_usage.dart';
import 'backup_archive_codec.dart';
import 'backup_empty_snapshot_store.dart';
import 'backup_manifest_codec.dart';
import 'restore_journal.dart';

final class BackupPaths {
  const BackupPaths({
    required this.documents,
    required this.support,
    required this.cache,
  });

  final String documents;
  final String support;
  final String cache;
}

enum BackupWorkerUnavailableReason { exited, timedOut, protocol, closed }

/// 协议已终止；发布状态只用于保留隔离或继续提交，不能重建 worker 内的句柄。
final class BackupWorkerUnavailable implements Exception {
  const BackupWorkerUnavailable({
    required this.reason,
    required this.committed,
    required this.publicationOpen,
  });

  final BackupWorkerUnavailableReason reason;
  final bool committed;
  final bool publicationOpen;

  @override
  String toString() => 'BackupWorkerUnavailable(${reason.name}, '
      'committed: $committed, publicationOpen: $publicationOpen)';
}

/// The worker owns file-system handles and a dedicated SQLite connection.
/// Secure model configuration and its credentials stay on the caller.
final class BackupWorkerClient {
  BackupWorkerClient._(this._isolate, this._commands, this._replies);

  static const _requestTimeout = Duration(minutes: 10);
  static const _controlTimeout = Duration(seconds: 15);
  static BackupWorkerUnavailable? _restoreReplayFailure;
  static BackupWorkerClient? _restoreOwner;

  /// 在途写入失去回执后，本进程不能确认原生操作已排空。
  static bool get restoreReplayAvailable => _restoreReplayFailure == null;

  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _replies;
  final _pending = <int, Completer<Object?>>{};
  int _nextId = 1;
  BackupWorkerUnavailableReason? _unavailableReason;
  bool _publicationOpen = false;
  bool _commitDecided = false;
  bool _usesRecoverableRestore = false;
  bool _usesDatabaseSnapshot = false;

  bool get isAvailable => _unavailableReason == null;
  bool get commitDecided => _commitDecided;
  bool get publicationOpen => _publicationOpen;

  static Future<BackupWorkerClient> start(BackupPaths paths) async {
    final ready = ReceivePort();
    final replies = ReceivePort();
    final startupStopped = Completer<BackupWorkerUnavailableReason>();
    BackupWorkerClient? client;
    Isolate? isolate;
    replies.listen(
      (message) {
        final active = client;
        if (active != null) {
          active._receive(message);
        } else if (!startupStopped.isCompleted) {
          startupStopped.complete(_unavailableReasonFor(message));
        }
      },
      onDone: () {
        final active = client;
        if (active != null) {
          active._workerClosed();
        } else if (!startupStopped.isCompleted) {
          startupStopped.complete(BackupWorkerUnavailableReason.exited);
        }
      },
    );
    try {
      isolate = await Isolate.spawn(
        _backupWorkerEntry,
        (ready.sendPort, replies.sendPort, RootIsolateToken.instance),
        onError: replies.sendPort,
        onExit: replies.sendPort,
        errorsAreFatal: true,
      );
      final initial = await Future.any<Object?>([
        ready.first,
        startupStopped.future,
      ]).timeout(
        _controlTimeout,
        onTimeout: () => BackupWorkerUnavailableReason.timedOut,
      );
      if (initial is! SendPort || startupStopped.isCompleted) {
        throw BackupWorkerUnavailable(
          reason: startupStopped.isCompleted
              ? await startupStopped.future
              : initial is BackupWorkerUnavailableReason
                  ? initial
                  : BackupWorkerUnavailableReason.protocol,
          committed: false,
          publicationOpen: false,
        );
      }
      final active = BackupWorkerClient._(isolate, initial, replies);
      client = active;
      await active._call('open', [paths.documents, paths.support, paths.cache]);
      return active;
    } catch (error) {
      isolate?.kill(priority: Isolate.immediate);
      replies.close();
      if (error is BackupWorkerUnavailable) rethrow;
      throw const BackupFailure(BackupFailureKind.storage);
    } finally {
      ready.close();
    }
  }

  Future<List<BackupSectionUsage>> measure(int modelBytes) async {
    _usesDatabaseSnapshot = true;
    final raw = await _call('measure', [modelBytes]);
    try {
      final result = <BackupSectionUsage>[];
      for (final value in raw as List<Object?>) {
        final usage = value as Map<Object?, Object?>;
        result.add(
          BackupSectionUsage(
            section: _section(usage),
            entryCount: usage['entries'] as int,
            byteCount: usage['bytes'] as int,
          ),
        );
      }
      return result;
    } catch (_) {
      throw const BackupFailure(BackupFailureKind.storage);
    }
  }

  Future<Map<BackupSection, int>> export(
    String workspace,
    Set<BackupSection> selected,
    List<int>? modelBytes,
    DateTime createdAt,
  ) async {
    if (selected.any(_usesSqlite)) _usesDatabaseSnapshot = true;
    final raw = await _call('export', [
      workspace,
      [for (final section in selected) section.name],
      modelBytes,
      createdAt.toUtc().toIso8601String(),
    ]);
    final counts = raw as Map<Object?, Object?>;
    return Map.unmodifiable({
      for (final section in selected) section: counts[section.name] as int,
    });
  }

  Future<BackupManifest> extract(String archive, String staging) async {
    final raw = await _call('extract', [archive, staging]);
    if (raw is! List<int>) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
    return BackupManifestCodec.decode(raw);
  }

  Future<void> validate(String stageRoot, Set<BackupSection> selected) async {
    await _call('validate', [
      stageRoot,
      [for (final section in selected) section.name],
    ]);
  }

  Future<void> publishRecoverable(RestoreJournal journal) async {
    _enterRecoverableRestore();
    await _call('publishRecoverable', _restoreArguments(journal));
  }

  Future<void> replayRestore(
    RestoreJournal journal, {
    required bool committed,
  }) async {
    _enterRecoverableRestore();
    await _call('replayRestore', [..._restoreArguments(journal), committed]);
  }

  static List<Object?> _restoreArguments(RestoreJournal journal) => [
    journal.id,
    journal.workspace.path,
    [for (final section in journal.sections) section.name],
  ];

  void _enterRecoverableRestore() {
    _requireAvailable();
    final failure = _restoreReplayFailure;
    if (failure != null) throw failure;
    if (_publicationOpen ||
        _pending.isNotEmpty ||
        (_restoreOwner != null && !identical(_restoreOwner, this))) {
      throw const BackupFailure(BackupFailureKind.busy);
    }
    _restoreOwner = this;
    _usesRecoverableRestore = true;
  }

  Future<void> publish(String stageRoot, Set<BackupSection> selected) async {
    _requireAvailable();
    if (_publicationOpen || _usesRecoverableRestore) {
      throw const BackupFailure(BackupFailureKind.busy);
    }
    _commitDecided = false;
    _publicationOpen = true;
    await _call('publish', [
      stageRoot,
      [for (final section in selected) section.name],
    ]);
  }

  Future<void> rollback() async {
    _requireAvailable();
    if (_commitDecided || _usesRecoverableRestore) {
      throw const BackupFailure(BackupFailureKind.storage);
    }
    await _call('rollback', const []);
    _publicationOpen = false;
  }

  Future<void> finalize() async {
    if (_usesRecoverableRestore) {
      throw const BackupFailure(BackupFailureKind.storage);
    }
    // 旧发布协议在等待回执前固定提交方向。
    _commitDecided = true;
    await _call('finalize', const []);
    _publicationOpen = false;
  }

  Future<List<int>> readStagedModel(String stageRoot) async {
    final raw = await _call('readModel', [stageRoot]);
    return (raw as List<Object?>).cast<int>();
  }

  Future<Object?> _call(String operation, List<Object?> arguments) async {
    _requireAvailable();
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    final deadline = operation == 'open' || operation == 'close'
        ? _controlTimeout
        : _requestTimeout;
    final timeout = Timer(deadline, () {
      _stop(BackupWorkerUnavailableReason.timedOut);
    });
    try {
      _commands.send(<Object?>[id, operation, ...arguments]);
      return await completer.future;
    } finally {
      timeout.cancel();
      _pending.remove(id);
    }
  }

  void _receive(Object? message) {
    if (!isAvailable) return;
    if (message is! (int, Object?, String?)) {
      _stop(_unavailableReasonFor(message));
      return;
    }
    final completer = _pending[message.$1];
    if (completer == null || completer.isCompleted) {
      return;
    }
    if (message.$3 == null) {
      completer.complete(message.$2);
    } else {
      completer.completeError(_failureFromCode(message.$3!));
    }
  }

  static BackupWorkerUnavailableReason _unavailableReasonFor(Object? message) {
    // onError 是错误/堆栈字符串列表；onExit 为 null，两者都永久终止协议。
    return message == null || message is List
        ? BackupWorkerUnavailableReason.exited
        : BackupWorkerUnavailableReason.protocol;
  }

  BackupWorkerUnavailable _unavailable() => BackupWorkerUnavailable(
    reason: _unavailableReason!,
    committed: _commitDecided,
    publicationOpen: _publicationOpen,
  );

  void _requireAvailable() {
    if (!isAvailable) throw _unavailable();
  }

  void _workerClosed() => _stop(BackupWorkerUnavailableReason.exited);

  void _stop(BackupWorkerUnavailableReason reason) {
    if (!isAvailable) return;
    _unavailableReason = reason;
    if (identical(_restoreOwner, this)) {
      if (reason != BackupWorkerUnavailableReason.closed) {
        _restoreReplayFailure ??= _unavailable();
      }
      _restoreOwner = null;
    }
    // 超时不能当作取消成功；保留发布状态，让调用方维持写入隔离。
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(_unavailable());
      }
    }
    _pending.clear();
    _replies.close();
    _isolate.kill(priority: Isolate.immediate);
  }

  Future<void> close() async {
    if (!isAvailable) {
      if (_publicationOpen ||
          ((_usesRecoverableRestore || _usesDatabaseSnapshot) &&
              _unavailableReason != BackupWorkerUnavailableReason.closed)) {
        throw _unavailable();
      }
      return;
    }
    if (_publicationOpen) {
      if (_commitDecided) {
        await finalize();
      } else {
        await rollback();
      }
    }
    await _call('close', const []);
    _stop(BackupWorkerUnavailableReason.closed);
  }
}

Future<void> _backupWorkerEntry(
  (SendPort, SendPort, RootIsolateToken?) ports,
) async {
  final token = ports.$3;
  if (token != null) BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  final commands = ReceivePort();
  final replies = ports.$2;
  ports.$1.send(commands.sendPort);
  Directory? documents;
  Directory? support;
  Directory? cache;
  late DatabaseDriverPort driver;
  SqliteDriverStore? sqlite;
  _BackupDatabaseSnapshot? databaseSnapshot;
  final commits = <BackupCommit>[];
  Directory? transactionRollbackRoot;
  var commitDecided = false;

  Future<void> closeDatabaseSnapshot() async {
    await databaseSnapshot?.close();
    databaseSnapshot = null;
  }

  Future<T> withDatabaseSnapshot<T>(
    Directory staging,
    Future<T> Function(SqliteNamespaceStore) action,
  ) async {
    // 清理失败时保留句柄；下次操作或关闭 worker 时先重试。
    await closeDatabaseSnapshot();
    final capability = driver.snapshotCapability;
    if (capability == null) {
      throw const SqliteStoreException(
        SqliteStoreIssue.unavailable,
        'Database driver does not support snapshots',
      );
    }
    final snapshot = _BackupDatabaseSnapshot(capability, sqlite!, staging);
    databaseSnapshot = snapshot;
    final T result;
    try {
      result = await action(await snapshot.open());
    } catch (error, stackTrace) {
      try {
        await closeDatabaseSnapshot();
      } catch (_) {
        // 清理失败的句柄保留至下次操作或关闭；原始导出错误仍交给调用方。
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
    await closeDatabaseSnapshot();
    return result;
  }

  Future<List<BackupSectionParticipant>> participants({
    SqliteNamespaceStore? snapshot,
    Directory? restoreStage,
    Directory? restoreRollback,
  }) async {
    final docs = documents;
    final resources = support;
    if (docs == null || resources == null) {
      throw const FileSystemException('Backup worker is not open');
    }
    return (await AppStorageRegistry.create(
      documents: docs,
      support: resources,
      sqlite: snapshot ?? sqlite!,
      restoreStage: restoreStage,
      restoreRollback: restoreRollback,
    )).backupParticipants;
  }

  Future<RestoreJournal> openRestore(List<Object?> args) async {
    final journal = await RestoreJournal.open(support!, args[0] as String);
    final selected = _sections(args[2]);
    if (journal.workspace.path != args[1] ||
        journal.sections.length != selected.length ||
        !journal.sections.containsAll(selected)) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
    return journal;
  }

  Future<Object?> execute(String operation, List<Object?> args) async {
    switch (operation) {
      case 'open':
        documents = Directory(args[0] as String);
        support = Directory(args[1] as String);
        cache = Directory(args[2] as String);
        driver = DriftDatabaseDriver(
          documentsDirectory: () async => documents!,
        );
        sqlite = driver.openDocumentStore();
        return true;
      case 'close':
        if (transactionRollbackRoot != null) {
          throw const FileSystemException('Backup transaction is still open');
        }
        await closeDatabaseSnapshot();
        await sqlite?.closeWithTimeout(const Duration(seconds: 5));
        sqlite = null;
        return true;
      case 'measure':
        return withDatabaseSnapshot(cache!, (snapshot) async {
          final result = <BackupSectionUsage>[];
          for (final participant in await participants(snapshot: snapshot)) {
            result.add(await participant.measure());
          }
          result.add(
            BackupSectionUsage(
              section: BackupSection.models,
              entryCount: 1,
              byteCount: args[0] as int,
            ),
          );
          result.sort((a, b) => a.section.index.compareTo(b.section.index));
          return [
            for (final usage in result)
              <Object?, Object?>{
                'section': usage.section.name,
                'entries': usage.entryCount,
                'bytes': usage.byteCount,
              },
          ];
        });
      case 'export':
        final workspace = args[0] as String;
        final selected = _sections(args[1]);
        final includesDatabase = selected.any(_usesSqlite);
        Future<Map<String, int>> collect(SqliteNamespaceStore? snapshot) async =>
            _export(
              await participants(snapshot: snapshot),
              workspace,
              selected,
              (args[2] as List<Object?>?)?.cast<int>(),
              DateTime.parse(args[3] as String).toUtc(),
            );
        if (!includesDatabase) return collect(null);
        return withDatabaseSnapshot(Directory(workspace), collect);
      case 'extract':
        final manifest = await BackupArchiveCodec.extract(
          File(args[0] as String),
          Directory(args[1] as String),
        );
        return BackupManifestCodec.encode(manifest);
      case 'validate':
        final stage = Directory(args[0] as String);
        final selected = _sections(args[1]);
        for (final participant in await participants()) {
          if (!selected.contains(participant.section)) {
            continue;
          }
          await participant.validate(
            Directory('${stage.path}/sections/${participant.section.name}'),
          );
        }
        if (selected.contains(BackupSection.models)) {
          await ModelBackupParticipant.readStage(
            Directory('${stage.path}/sections/models'),
          );
        }
        return true;
      case 'publishRecoverable':
        final journal = await openRestore(args);
        if (journal.phase != RestoreJournalPhase.publishing) {
          throw const BackupFailure(BackupFailureKind.storage);
        }
        await _verifyRestoreDirectories(journal, publishing: true);
        final selected = _selectRestoreParticipants(
          await participants(restoreStage: journal.stage),
          journal.sections,
        );
        for (final participant in selected) {
          final (stage, rollback) = _restoreDirectories(journal, participant);
          if (participant is FileBackupParticipant) {
            await participant.publishRecoverable(stage, rollback);
          } else if (participant is SqliteBackupParticipant) {
            await participant.publishRecoverable(stage, rollback, journal.id);
          }
        }
        return true;
      case 'replayRestore':
        final journal = await openRestore(args);
        final committed = args[3] as bool;
        if (journal.phase != (committed
            ? RestoreJournalPhase.committed
            : RestoreJournalPhase.publishing)) {
          throw const BackupFailure(BackupFailureKind.storage);
        }
        if (committed) {
          await _finalizeRestore(sqlite!, journal);
          return true;
        }
        await _verifyRestoreDirectories(journal, publishing: false);
        final selected = _selectRestoreParticipants(
          await participants(restoreRollback: journal.rollback),
          journal.sections,
        );
        await _rollbackRestore(selected, journal);
        return true;
      case 'publish':
        if (commits.isNotEmpty || transactionRollbackRoot != null) {
          throw const FileSystemException('Backup transaction already open');
        }
        commitDecided = false;
        final stage = Directory(args[0] as String);
        final selected = _sections(args[1]);
        final rollbackRoot = Directory(
          '${cache!.path}/backup-rollback-'
          '${DateTime.now().microsecondsSinceEpoch}',
        );
        transactionRollbackRoot = rollbackRoot;
        try {
          for (final participant in await participants()) {
            if (!selected.contains(participant.section)) {
              continue;
            }
            commits.add(
              await participant.publish(
                Directory('${stage.path}/sections/${participant.section.name}'),
                Directory('${rollbackRoot.path}/${participant.section.name}'),
              ),
            );
          }
          return true;
        } catch (error) {
          if (error is BackupCommitFailure && !commits.contains(error.commit)) {
            commits.add(error.commit);
          }
          final rollbackFailed = await _rollbackAll(commits);
          if (rollbackFailed) {
            throw const FileSystemException('Backup rollback failed');
          }
          await _deleteRollbackRoot(transactionRollbackRoot);
          transactionRollbackRoot = null;
          if (error is BackupCommitFailure) {
            throw const FileSystemException(
              'Backup publication rollback failed',
            );
          }
          rethrow;
        }
      case 'rollback':
        if (commitDecided) {
          throw const FileSystemException('Backup transaction is committed');
        }
        final failures = await _rollbackAll(commits);
        if (failures) {
          throw const FileSystemException('Backup rollback failed');
        }
        await _deleteRollbackRoot(transactionRollbackRoot);
        transactionRollbackRoot = null;
        return true;
      case 'finalize':
        commitDecided = true;
        while (commits.isNotEmpty) {
          await commits.last.finalizeCommit();
          commits.removeLast();
        }
        await _deleteRollbackRoot(transactionRollbackRoot);
        transactionRollbackRoot = null;
        return true;
      case 'readModel':
        final root = Directory('${args[0] as String}/sections/models');
        await ModelBackupParticipant.readStage(root);
        return File('${root.path}/${ModelBackupParticipant.fileName}')
            .readAsBytes();
      default:
        throw const FormatException('Unknown backup operation');
    }
  }

  try {
    await for (final message in commands) {
      if (message is! List<Object?> ||
          message.length < 2 ||
          message[0] is! int ||
          message[1] is! String) {
        continue;
      }
      final id = message[0] as int;
      final operation = message[1] as String;
      try {
        final result = await execute(operation, message.sublist(2));
        replies.send((id, result, null));
        if (operation == 'close') {
          break;
        }
      } on BackupFailure catch (error) {
        replies.send((id, null, error.kind.name));
      } on FileSystemException {
        replies.send((id, null, BackupFailureKind.storage.name));
      } on SqliteStoreException {
        replies.send((id, null, BackupFailureKind.storage.name));
      } on SqliteException {
        replies.send((id, null, BackupFailureKind.storage.name));
      } on DriftRemoteException {
        replies.send((id, null, BackupFailureKind.storage.name));
      } on PlatformException {
        replies.send((id, null, BackupFailureKind.storage.name));
      } catch (_) {
        replies.send((id, null, BackupFailureKind.corrupted.name));
      }
    }
  } finally {
    commands.close();
    try {
      await closeDatabaseSnapshot();
    } finally {
      await sqlite?.closeWithTimeout(const Duration(seconds: 5));
    }
  }
}

// 私有父目录先取得所有权，连快照创建后驱动关闭失败留下的子目录也统一回收。
final class _BackupDatabaseSnapshot {
  _BackupDatabaseSnapshot(this.capability, this.source, this.staging);

  final SqliteSnapshotCapability capability;
  final SqliteDriverStore source;
  final Directory staging;
  Directory? _root;
  SqliteNamespaceStore? _store;

  Future<SqliteNamespaceStore> open() async {
    if (await FileSystemEntity.type(staging.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid backup snapshot directory');
    }
    final root = await staging.createTemp('.backup-database-');
    _root = root;
    final snapshot = await capability.exportSnapshot(root.path, source: source);
    // null 固定为空视图；不能退回活动库读取，以免混入快照之后的新建数据。
    final SqliteNamespaceStore store = snapshot == null
        ? BackupEmptySnapshotStore()
        : capability.openSnapshot(snapshot);
    _store = store;
    return store;
  }

  Future<void> close() async {
    // 连接关闭确认后才删除快照；关闭失败时保留连接和目录供重试。
    await _store?.close();
    _store = null;
    final root = _root;
    if (root == null) return;
    final type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await root.delete(recursive: true);
    } else if (type != FileSystemEntityType.notFound) {
      throw const FileSystemException('Invalid backup snapshot directory');
    }
    _root = null;
  }
}

bool _usesSqlite(BackupSection section) =>
    section == BackupSection.tables ||
    section == BackupSection.rules ||
    section == BackupSection.cardStorage;

Future<void> _verifyRestoreDirectories(
  RestoreJournal journal, {
  required bool publishing,
}) async {
  final stages = Directory('${journal.stage.path}/sections');
  Future<void> check(Directory directory, {required bool allowMissing}) async {
    final type = await FileSystemEntity.type(directory.path, followLinks: false);
    if (type != FileSystemEntityType.directory &&
        !(allowMissing && type == FileSystemEntityType.notFound)) {
      throw const FileSystemException('Invalid restore directory');
    }
  }

  await check(journal.stage, allowMissing: !publishing);
  await check(stages, allowMissing: !publishing);
  await check(journal.rollback, allowMissing: false);
  for (final section in journal.sections) {
    await check(
      Directory('${stages.path}/${section.name}'),
      allowMissing: !publishing,
    );
    await check(
      Directory('${journal.rollback.path}/${section.name}'),
      allowMissing: true,
    );
  }
}

List<BackupSectionParticipant> _selectRestoreParticipants(
  List<BackupSectionParticipant> available,
  Set<BackupSection> sections,
) {
  // 模型配置由上层使用安全存储处理；worker 按注册顺序处理其余分区。
  final remaining = Set.of(sections)..remove(BackupSection.models);
  final result = <BackupSectionParticipant>[];
  for (final participant in available) {
    if (!sections.contains(participant.section)) continue;
    if (!remaining.remove(participant.section) ||
        (participant is! FileBackupParticipant &&
            participant is! SqliteBackupParticipant)) {
      throw const BackupFailure(BackupFailureKind.storage);
    }
    result.add(participant);
  }
  if (remaining.isNotEmpty) {
    throw const BackupFailure(BackupFailureKind.storage);
  }
  return result;
}

(Directory, Directory) _restoreDirectories(
  RestoreJournal journal,
  BackupSectionParticipant participant,
) => (
  Directory('${journal.stage.path}/sections/${participant.section.name}'),
  Directory('${journal.rollback.path}/${participant.section.name}'),
);

Future<void> _rollbackRestore(
  List<BackupSectionParticipant> participants,
  RestoreJournal journal,
) async {
  Object? failure;
  StackTrace? failureStack;
  for (final participant in participants.reversed) {
    final (stage, rollback) = _restoreDirectories(journal, participant);
    try {
      if (participant is FileBackupParticipant) {
        await participant.recoverRollback(stage, rollback);
      } else if (participant is SqliteBackupParticipant) {
        await participant.recoverRollback(stage, rollback, journal.id);
      }
    } catch (error, stack) {
      // 继续回滚互不重叠的分区；有失败时由上层保留日志与恢复资料。
      failure ??= error;
      failureStack ??= stack;
    }
  }
  if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
}

Future<void> _finalizeRestore(
  SqliteNamespaceStore sqlite,
  RestoreJournal journal,
) async {
  // 提交后只清理 SQLite 发布标记，不依赖文件布局或恢复目录是否已清理。
  final registry = await AppStorageRegistry.create(
    documents: null,
    support: null,
    sqlite: sqlite,
  );
  for (final participant in registry.backupParticipants) {
    if (participant is SqliteBackupParticipant &&
        journal.sections.contains(participant.section)) {
      await participant.finalizeRecovery(journal.id);
    }
  }
}

Future<Map<String, int>> _export(
  List<BackupSectionParticipant> participants,
  String workspace,
  Set<BackupSection> selected,
  List<int>? modelBytes,
  DateTime createdAt,
) async {
  if (selected.isEmpty) {
    throw const FormatException('No backup sections selected');
  }
  final snapshot = Directory('$workspace/snapshot');
  await snapshot.create();
  final skipped = <String, int>{};
  final files = <BackupFileEntry>[];
  final sections = <BackupSectionManifest>[];
  final available = {
    for (final participant in participants) participant.section: participant,
  };
  for (final section in BackupSection.values.where(selected.contains)) {
    final root = Directory('${snapshot.path}/sections/${section.name}');
    await root.create(recursive: true);
    skipped[section.name] = 0;
    if (section == BackupSection.models) {
      if (modelBytes == null) {
        throw const BackupFailure(BackupFailureKind.storage);
      }
      await File('${root.path}/${ModelBackupParticipant.fileName}')
          .writeAsBytes(modelBytes, flush: true);
      await ModelBackupParticipant.readStage(root);
    } else {
      final participant = available[section];
      if (participant == null) {
        throw const BackupFailure(BackupFailureKind.storage);
      }
      final collection = await participant.collect(root);
      skipped[section.name] = collection.skippedEntries;
      await participant.validate(root);
    }
    final members = <BackupFileEntry>[];
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        final relative = entity.path
            .substring(root.path.length + 1)
            .replaceAll('\\', '/');
        members.add(
          BackupFileEntry(
            relativePath: 'sections/${section.name}/$relative',
            byteCount: await entity.length(),
            sha256: await BackupArchiveCodec.fileHash(entity),
          ),
        );
      }
    }
    members.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    files.addAll(members);
    sections.add(
      BackupSectionManifest(
        section: section,
        entryCount: members.length,
        byteCount: members.fold(0, (sum, file) => sum + file.byteCount),
        files: members,
      ),
    );
  }
  final manifest = BackupManifest(
    createdAt: createdAt,
    sections: sections,
    files: files,
  );
  BackupManifestCodec.encode(manifest);
  await BackupArchiveCodec.write(
    snapshot,
    File('$workspace/backup.zip'),
    manifest,
  );
  return skipped;
}

Set<BackupSection> _sections(Object? value) {
  if (value is! List<Object?>) {
    throw const FormatException('Invalid backup sections');
  }
  final result = <BackupSection>{};
  for (final name in value) {
    final section = name is String
        ? BackupSection.values.where((value) => value.name == name).firstOrNull
        : null;
    if (section == null || !result.add(section)) {
      throw const FormatException('Invalid backup sections');
    }
  }
  return result;
}

BackupSection _section(Object? value) {
  if (value is! Map<Object?, Object?> || value['section'] is! String) {
    throw const FormatException('Invalid measured backup section');
  }
  final section = BackupSection.values
      .where((section) => section.name == value['section'])
      .firstOrNull;
  if (section == null) {
    throw const FormatException('Invalid measured backup section');
  }
  return section;
}

Future<bool> _rollbackAll(List<BackupCommit> commits) async {
  for (var index = commits.length - 1; index >= 0; index--) {
    try {
      await commits[index].rollback();
      commits.removeAt(index);
    } catch (_) {
      // Keep only unfinished commits for the next rollback request.
    }
  }
  return commits.isNotEmpty;
}

Future<void> _deleteRollbackRoot(Directory? root) async {
  if (root == null) {
    return;
  }
  final type = await FileSystemEntity.type(root.path, followLinks: false);
  if (type == FileSystemEntityType.directory) {
    await root.delete(recursive: true);
  } else if (type != FileSystemEntityType.notFound) {
    throw const FileSystemException('Invalid backup rollback directory');
  }
}

BackupFailure _failureFromCode(String code) {
  final kind = BackupFailureKind.values
      .where((kind) => kind.name == code)
      .firstOrNull;
  return BackupFailure(kind ?? BackupFailureKind.storage);
}
