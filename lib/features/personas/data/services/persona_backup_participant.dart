// 通过现有人设映射器校验原样文档并参与整分区替换。
import 'dart:io';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import '../../domain/repositories/persona_repository.dart';
import '../repositories/local_persona_repository.dart';
import 'persona_library_mapper.dart';

final class PersonaBackupParticipant extends FileBackupParticipant {
  PersonaBackupParticipant(this.documents);
  final Directory documents;
  static const fileName = LocalPersonaRepository.fileName;
  @override
  BackupSection get section => BackupSection.personas;
  @override
  List<BackupStorageArea> get areas => [BackupStorageArea(archivePath: fileName,
    target: File('${documents.path}/$fileName'), isDirectory: false)];
  @override
  bool accepts(String path) => path == fileName;
  @override
  Future<void> validateRecord(Map<String, File> files) async {
    try {
      PersonaLibraryMapper.decode(await readBackupJsonFile(files.values.single, PersonaLibraryMapper.maxBytes));
    } on PersonaException catch (error) {
      if (error.issue == PersonaIssue.tooLarge) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      rethrow;
    }
  }
}
