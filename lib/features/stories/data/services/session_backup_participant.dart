// 原样校验会话及整理与书签侧车，以公开映射入口兼容会话版本演进。
import 'dart:io';
import 'package:nyx/core/storage/backup_publication.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import '../../domain/models/chat_session_failure.dart';
import 'chat_bookmark_mapper.dart';
import 'chat_history_mapper.dart';
import 'chat_session_mapper.dart';

final class SessionBackupParticipant extends FileBackupParticipant {
  SessionBackupParticipant(this.documents, {List<String> bookmarkNames = const []})
    : bookmarkNames = List.unmodifiable(bookmarkNames);
  final Directory documents;
  final List<String> bookmarkNames;
  static const _history = 'chat-history-organization-v1.json';
  static const _prefix = 'nyx-chat-bookmarks-v1-';
  static String? bookmarkId(String name) {
    if (!name.startsWith(_prefix) || !name.endsWith('.json')) {
      return null;
    }
    final id = name.substring(_prefix.length, name.length - 5);
    return ChatSessionMapper.isSafeId(id) ? id : null;
  }
  static Future<List<String>> listBookmarks(Directory documents) async {
    final result = <String>[];
    var visited = 0;
    await for (final entry in documents.list(followLinks: false)) {
      if (++visited > 60000) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      final name = entry.uri.pathSegments.last;
      if (bookmarkId(name) != null && entry is File) {
        result.add(name);
      }
    }
    return result;
  }
  @override
  BackupSection get section => BackupSection.sessions;
  @override
  List<BackupStorageArea> get areas => [
    BackupStorageArea(archivePath: 'chat-sessions-v1', target: Directory('${documents.path}/chat-sessions-v1'), isDirectory: true),
    BackupStorageArea(archivePath: _history, target: File('${documents.path}/$_history'), isDirectory: false),
    for (final name in bookmarkNames) BackupStorageArea(archivePath: name, target: File('${documents.path}/$name'), isDirectory: false),
  ];
  @override
  bool accepts(String path) {
    if (path == _history || bookmarkId(path) != null) {
      return true;
    }
    final parts = path.split('/');
    return parts.length == 2 && parts[0] == 'chat-sessions-v1' && parts[1].endsWith('.json') &&
      ChatSessionMapper.isSafeId(parts[1].substring(0, parts[1].length - 5));
  }
  @override
  Future<Map<String, File>> stagedFiles(Directory sectionRoot) async {
    // Staged bookmark names are also areas; no dependency on the current disk index.
    final names = await listBookmarks(sectionRoot);
    final reader = SessionBackupParticipant(documents, bookmarkNames: {...bookmarkNames, ...names}.toList());
    return reader._readStage(sectionRoot);
  }
  Future<Map<String, File>> _readStage(Directory root) => super.stagedFiles(root);
  @override
  Future<void> validateRecord(Map<String, File> files) async {
    try {
      await _validateRecord(files);
    } on ChatSessionFailure catch (error) {
      if (error.kind == ChatSessionFailureKind.tooLarge) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      rethrow;
    }
  }
  Future<void> _validateRecord(Map<String, File> files) async {
    final path = files.keys.single;
    final file = files.values.single;
    if (path == _history) {
      ChatHistoryMapper.decode(await readBackupJsonFile(file, ChatHistoryMapper.maxBytes));
    } else if (bookmarkId(path) case final id?) {
      ChatBookmarkMapper.decode(await readBackupJsonFile(file, ChatBookmarkMapper.maxBytes), id);
    } else {
      final name = path.split('/').last;
      ChatSessionMapper.decode(await readBackupJsonFile(file, ChatSessionMapper.maxFileBytes),
        fileId: name.substring(0, name.length - 5), recoverInterrupted: false);
    }
  }
  @override
  Future<BackupCommit> publish(Directory sectionRoot, Directory rollbackRoot) async {
    await validate(sectionRoot);
    final names = {...await listBookmarks(documents), ...await listBookmarks(sectionRoot)};
    final replacements = [
      for (final area in SessionBackupParticipant(documents, bookmarkNames: names.toList()).areas)
        BackupReplacement(staged: area.isDirectory
          ? await Directory('${sectionRoot.path}/${area.archivePath}').create(recursive: true)
          : File('${sectionRoot.path}/${area.archivePath}'), destination: area.target,
          kind: area.isDirectory ? BackupReplacementKind.directory : BackupReplacementKind.file),
    ];
    return BackupPublication(stageRoot: sectionRoot, rollbackRoot: rollbackRoot, replacements: replacements).publish();
  }
}
