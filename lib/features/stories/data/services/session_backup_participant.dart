// 原样校验会话及整理与书签侧车，以公开映射入口兼容会话版本演进。
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:nyx/core/storage/backup_publication.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/core/storage/backup_failure.dart';
import 'package:nyx/core/storage/backup_section.dart';
import 'package:nyx/features/image_generation/domain/models/session_visual_cast.dart';
import '../../domain/models/chat_image_attachment.dart';
import '../../domain/models/chat_session_failure.dart';
import '../repositories/local_chat_history_repository.dart';
import 'chat_bookmark_mapper.dart';
import 'chat_history_mapper.dart';
import 'chat_session_file_store.dart';
import 'chat_session_mapper.dart';

final class SessionBackupParticipant extends FileBackupParticipant {
  SessionBackupParticipant(this.documents, {List<String> bookmarkNames = const []})
    : bookmarkNames = List.unmodifiable(bookmarkNames);
  final Directory documents;
  final List<String> bookmarkNames;
  static const _history = LocalChatHistoryRepository.fileName;
  static const _sessions = ChatSessionFileStore.defaultDirectoryName;
  static const _chatMedia = 'chat-media';
  static const _imageStudio = 'image-studio';
  static const _maxVisualStateBytes = 16 * 1024 * 1024;
  static const _maxVisualImageBytes = 32 * 1024 * 1024;
  static final _chatMediaPath = RegExp(r'^chat-media/([a-f0-9]{64})\.jpg$');
  static final _visualStatePath = RegExp(
    r'^image-studio/sessions/([a-zA-Z0-9_-]+)\.json$',
  );
  static final _visualMediaPath = RegExp(
    r'^image-studio/media/([a-f0-9]{64})\.(?:png|webp|jpg)$',
  );
  static final _legacyVisualMediaPath = RegExp(
    r'^image-studio/media/[a-zA-Z0-9._-]+\.(?:png|webp|jpg)$',
  );
  static Future<List<String>> listBookmarks(Directory documents) async {
    final result = <String>[];
    var visited = 0;
    await for (final entry in documents.list(followLinks: false)) {
      if (++visited > 60000) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last;
      if (ChatBookmarkMapper.sessionIdFromFileName(name) != null) {
        result.add(name);
      }
    }
    return result;
  }
  @override
  BackupSection get section => BackupSection.sessions;
  // 会话包含已导入的完整角色和开场，不按旧单文件配额静默跳过记录。
  @override
  int? get maxFileBytes => null;
  @override
  List<BackupStorageArea> get areas => [
    BackupStorageArea(archivePath: _sessions, target: Directory('${documents.path}/$_sessions'), isDirectory: true),
    BackupStorageArea(archivePath: _history, target: File('${documents.path}/$_history'), isDirectory: false),
    BackupStorageArea(archivePath: _chatMedia, target: Directory('${documents.path}/$_chatMedia'), isDirectory: true),
    BackupStorageArea(archivePath: _imageStudio, target: Directory('${documents.path}/$_imageStudio'), isDirectory: true),
    for (final name in bookmarkNames) BackupStorageArea(archivePath: name, target: File('${documents.path}/$name'), isDirectory: false),
  ];
  @override
  bool accepts(String path) {
    if (path == _history || ChatBookmarkMapper.sessionIdFromFileName(path) != null) {
      return true;
    }
    if (_chatMediaPath.hasMatch(path) ||
        _visualStatePath.hasMatch(path) ||
        _visualMediaPath.hasMatch(path) ||
        _legacyVisualMediaPath.hasMatch(path)) {
      return true;
    }
    final parts = path.split('/');
    return parts.length == 2 && parts[0] == _sessions && parts[1].endsWith('.json') &&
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
    } else if (ChatBookmarkMapper.sessionIdFromFileName(path) case final id?) {
      ChatBookmarkMapper.decode(await readBackupJsonFile(file, ChatBookmarkMapper.maxBytes), id);
    } else if (_chatMediaPath.firstMatch(path) case final match?) {
      final bytes = await readBackupFile(file, ChatImageAttachment.maxJpegBytes);
      if (bytes.isEmpty || sha256.convert(bytes).toString() != match.group(1)) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
    } else if (_visualStatePath.firstMatch(path) case final match?) {
      final bytes = await readBackupJsonFile(file, _maxVisualStateBytes);
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, Object?>) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      SessionVisualState.fromJson(match.group(1)!, decoded);
    } else if (_visualMediaPath.firstMatch(path) case final match?) {
      final bytes = await readBackupFile(file, _maxVisualImageBytes);
      if (bytes.isEmpty || sha256.convert(bytes).toString() != match.group(1)) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
    } else if (_legacyVisualMediaPath.hasMatch(path)) {
      final bytes = await readBackupFile(file, _maxVisualImageBytes);
      if (bytes.isEmpty) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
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
