// 通过现有人设映射器校验原样文档，连同托管头像目录参与整分区替换。
import 'dart:io';
import 'package:nyx/core/platform/bounded_raster_image.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import '../../domain/repositories/persona_repository.dart';
import '../repositories/local_persona_repository.dart';
import 'persona_avatar_store.dart';
import 'persona_library_mapper.dart';

final class PersonaBackupParticipant extends FileBackupParticipant {
  PersonaBackupParticipant(this.documents);
  final Directory documents;
  static const fileName = LocalPersonaRepository.fileName;
  static const _avatars = PersonaAvatarStore.directoryName;
  static final _avatar = RegExp('^$_avatars/' r'persona-avatar-[0-9a-f]{64}\.png$');
  @override
  BackupSection get section => BackupSection.personas;
  @override
  List<BackupStorageArea> get areas => [
    BackupStorageArea(archivePath: fileName,
      target: File('${documents.path}/$fileName'), isDirectory: false),
    BackupStorageArea(archivePath: _avatars,
      target: Directory('${documents.path}/$_avatars'), isDirectory: true),
  ];
  @override
  bool accepts(String path) => path == fileName || _avatar.hasMatch(path);
  @override
  Future<void> validateRecord(Map<String, File> files) async {
    final path = files.keys.single;
    final file = files.values.single;
    if (path != fileName) {
      try {
        final bytes = await readBackupFile(file, BoundedRasterImage.maxBytes);
        BoundedRasterImage.validateStoredPng(bytes);
        if (path != '$_avatars/${PersonaAvatarStore.idFor(bytes)}') {
          throw const FormatException('Persona avatar digest mismatch');
        }
      } on RasterImageTooLarge {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      return;
    }
    try {
      PersonaLibraryMapper.decode(await readBackupJsonFile(file, PersonaLibraryMapper.maxBytes));
    } on PersonaException catch (error) {
      if (error.issue == PersonaIssue.tooLarge) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      rethrow;
    }
  }
}
