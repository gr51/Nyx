// 在后台隔离区枚举分区、生成快照、统计占用并维护恢复发布事务。
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/sqflite_document_store.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/appearance/data/services/appearance_backup_participant.dart';
import 'package:nyx/features/chat_resources/data/services/resource_backup_participant.dart';
import 'package:nyx/features/library/data/services/character_backup_participant.dart';
import 'package:nyx/features/model_settings/data/services/model_backup_participant.dart';
import 'package:nyx/features/personas/data/services/persona_backup_participant.dart';
import 'package:nyx/features/plugins/data/services/plugin_backup_participant.dart';
import 'package:nyx/features/rules/data/services/rule_backup_participant.dart';
import 'package:nyx/features/stories/data/services/session_backup_participant.dart';
import 'package:nyx/features/tables/data/services/table_backup_participant.dart';

import '../../domain/backup_failure.dart';
import '../../domain/backup_manifest.dart';
import '../../domain/backup_section.dart';
import '../../domain/backup_usage.dart';
import 'backup_archive_codec.dart';
import 'backup_manifest_codec.dart';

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

/// The worker owns file-system handles and a dedicated SQLite connection.
/// Secure model configuration and its credentials stay on the caller.
final class BackupWorkerClient {
  BackupWorkerClient._(this._isolate, this._commands, this._replies);

  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _replies;
  final _pending = <int, Completer<Object?>>{};
  int _nextId = 1;
  bool _closed = false;

  static Future<BackupWorkerClient> start(BackupPaths paths) async {
    final ready = ReceivePort();
    final replies = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        _backupWorkerEntry,
        (ready.sendPort, replies.sendPort, RootIsolateToken.instance),
        onError: replies.sendPort,
        onExit: replies.sendPort,
        errorsAreFatal: true,
      );
      final initial = await ready.first.timeout(const Duration(seconds: 15));
      if (initial is! SendPort) {
        throw const BackupFailure(BackupFailureKind.storage);
      }
      final client = BackupWorkerClient._(isolate, initial, replies);
      replies.listen(client._receive, onDone: client._workerClosed);
      await client._call('open', [paths.documents, paths.support, paths.cache]);
      return client;
    } catch (_) {
      isolate?.kill(priority: Isolate.immediate);
      replies.close();
      throw const BackupFailure(BackupFailureKind.storage);
    } finally {
      ready.close();
    }
  }

  Future<List<BackupSectionUsage>> measure(int modelBytes) async {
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

  Future<void> publish(String stageRoot, Set<BackupSection> selected) async {
    await _call('publish', [
      stageRoot,
      [for (final section in selected) section.name],
    ]);
  }

  Future<void> rollback() async {
    await _call('rollback', const []);
  }

  Future<void> finalize() async {
    await _call('finalize', const []);
  }

  Future<List<int>> readStagedModel(String stageRoot) async {
    final raw = await _call('readModel', [stageRoot]);
    return (raw as List<Object?>).cast<int>();
  }

  Future<Object?> _call(String operation, List<Object?> arguments) async {
    if (_closed) {
      throw const BackupFailure(BackupFailureKind.storage);
    }
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    _commands.send(<Object?>[id, operation, ...arguments]);
    try {
      return await completer.future;
    } finally {
      _pending.remove(id);
    }
  }

  void _receive(Object? message) {
    if (message is! (int, Object?, String?)) {
      _closed = true;
      for (final completer in _pending.values) {
        if (!completer.isCompleted) {
          completer.completeError(
            const BackupFailure(BackupFailureKind.storage),
          );
        }
      }
      _pending.clear();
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

  void _workerClosed() {
    _closed = true;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(const BackupFailure(BackupFailureKind.storage));
      }
    }
    _pending.clear();
  }

  Future<void> close() async {
    if (_closed) {
      _replies.close();
      _isolate.kill(priority: Isolate.immediate);
      return;
    }
    try {
      await _call('close', const []).timeout(const Duration(seconds: 2));
    } catch (_) {
      // The caller has already finished or failed its operation.
    }
    _closed = true;
    _replies.close();
    _isolate.kill(priority: Isolate.beforeNextEvent);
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
  SqfliteDocumentStore? sqlite;
  var commits = <BackupCommit>[];
  Directory? transactionRollbackRoot;

  Future<List<BackupSectionParticipant>> participants() async {
    final docs = documents;
    final resources = support;
    if (docs == null || resources == null) {
      throw const FileSystemException('Backup worker is not open');
    }
    return [
      CharacterBackupParticipant(docs),
      PersonaBackupParticipant(docs),
      SessionBackupParticipant(
        docs,
        bookmarkNames: await SessionBackupParticipant.listBookmarks(docs),
      ),
      ResourceBackupParticipant(docs),
      AppearanceBackupParticipant(docs, resources),
      PluginBackupParticipant(docs, resources),
      TableBackupParticipant(sqlite!),
      RuleBackupParticipant(sqlite!),
    ];
  }

  Future<Object?> execute(String operation, List<Object?> args) async {
    switch (operation) {
      case 'open':
        documents = Directory(args[0] as String);
        support = Directory(args[1] as String);
        cache = Directory(args[2] as String);
        sqlite = SqfliteDocumentStore(
          documentsDirectory: () async => documents!,
          singleInstance: false,
        );
        return true;
      case 'close':
        if (await _rollbackAll(commits)) {
          throw const FileSystemException('Backup close rollback failed');
        }
        commits = <BackupCommit>[];
        await _deleteRollbackRoot(transactionRollbackRoot);
        transactionRollbackRoot = null;
        await sqlite?.close();
        return true;
      case 'measure':
        final result = <BackupSectionUsage>[];
        for (final participant in await participants()) {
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
      case 'export':
        return _export(
          await participants(),
          args[0] as String,
          _sections(args[1]),
          (args[2] as List<Object?>?)?.cast<int>(),
          DateTime.parse(args[3] as String).toUtc(),
        );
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
      case 'publish':
        if (commits.isNotEmpty || transactionRollbackRoot != null) {
          throw const FileSystemException('Backup transaction already open');
        }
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
          commits = <BackupCommit>[];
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
        final failures = await _rollbackAll(commits);
        if (failures) {
          throw const FileSystemException('Backup rollback failed');
        }
        commits = <BackupCommit>[];
        await _deleteRollbackRoot(transactionRollbackRoot);
        transactionRollbackRoot = null;
        return true;
      case 'finalize':
        for (final commit in commits.reversed) {
          await commit.finalizeCommit();
        }
        commits = <BackupCommit>[];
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
    } on PlatformException {
      replies.send((id, null, BackupFailureKind.storage.name));
    } catch (_) {
      replies.send((id, null, BackupFailureKind.corrupted.name));
    }
  }
  commands.close();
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
  var failed = false;
  for (final commit in commits.reversed) {
    try {
      await commit.rollback();
    } catch (_) {
      failed = true;
    }
  }
  return failed;
}

Future<void> _deleteRollbackRoot(Directory? root) async {
  if (root == null) {
    return;
  }
  try {
    final type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await root.delete(recursive: true);
    }
  } on FileSystemException {
    // Private cache cleanup can be retried by the next maintenance pass.
  }
}

BackupFailure _failureFromCode(String code) {
  final kind = BackupFailureKind.values
      .where((kind) => kind.name == code)
      .firstOrNull;
  return BackupFailure(kind ?? BackupFailureKind.storage);
}
