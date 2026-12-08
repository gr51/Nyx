// 对记忆默认值和按会话命名的记忆侧车执行有界备份与完整分区替换。
import 'dart:io';

import 'package:nyx/core/storage/backup_failure.dart';
import 'package:nyx/core/storage/backup_publication.dart';
import 'package:nyx/core/storage/backup_section.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';

import 'memory_mapper.dart';

final class MemoryBackupParticipant extends FileBackupParticipant {
  MemoryBackupParticipant(this.documents, {List<String> sessionNames = const []})
    : sessionNames = List.unmodifiable(sessionNames);

  final Directory documents;
  final List<String> sessionNames;

  static Future<List<String>> listSessions(Directory root) async {
    final names = <String>[];
    var visited = 0;
    await for (final entry in root.list(followLinks: false)) {
      if (++visited > 60000) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last;
      if (MemoryMapper.isMemorySidecarFileName(name)) names.add(name);
    }
    return names;
  }

  @override
  BackupSection get section => BackupSection.memory;

  @override
  int get maxFileBytes => MemoryMapper.maxBytes;

  @override
  List<BackupStorageArea> get areas => [
    for (final name in [MemoryMapper.settingsFileName, ...sessionNames])
      BackupStorageArea(
        archivePath: name,
        target: File('${documents.path}/$name'),
        isDirectory: false,
      ),
  ];

  @override
  bool accepts(String path) =>
      path == MemoryMapper.settingsFileName ||
      MemoryMapper.isMemorySidecarFileName(path);

  @override
  Future<Map<String, File>> stagedFiles(Directory sectionRoot) async {
    final reader = MemoryBackupParticipant(
      documents,
      sessionNames: {...sessionNames, ...await listSessions(sectionRoot)}.toList(),
    );
    return reader._readStage(sectionRoot);
  }

  Future<Map<String, File>> _readStage(Directory root) => super.stagedFiles(root);

  @override
  Future<void> validateRecord(Map<String, File> files) async {
    final name = files.keys.single;
    final bytes = await readBackupJsonFile(files.values.single, maxFileBytes);
    if (name == MemoryMapper.settingsFileName) {
      MemoryMapper.decodeSettings(bytes);
    } else if (MemoryMapper.sessionIdFromFileName(name) case final sessionId?) {
      MemoryMapper.decodeSession(bytes, sessionId);
    } else {
      MemoryMapper.decodeCharacterEntries(
        bytes,
        MemoryMapper.characterIdFromFileName(name)!,
      );
    }
  }

  @override
  Future<BackupCommit> publish(Directory sectionRoot, Directory rollbackRoot) async {
    await validate(sectionRoot);
    final names = {...await listSessions(documents), ...await listSessions(sectionRoot)};
    final participant = MemoryBackupParticipant(documents, sessionNames: names.toList());
    return BackupPublication(
      stageRoot: sectionRoot,
      rollbackRoot: rollbackRoot,
      replacements: [
        for (final area in participant.areas)
          BackupReplacement(
            staged: File('${sectionRoot.path}/${area.archivePath}'),
            destination: area.target,
            kind: BackupReplacementKind.file,
          ),
      ],
    ).publish();
  }
}
