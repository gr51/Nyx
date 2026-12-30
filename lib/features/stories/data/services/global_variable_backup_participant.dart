// 复用全局变量完整日志校验器，独立备份变量文件而不触及其他会话分区。
import 'dart:io';

import 'package:nyx/core/storage/backup_section.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';

import '../../domain/models/chat_session_failure.dart';
import 'global_variable_mapper.dart';
import 'variable_file_store.dart';

final class GlobalVariableBackupParticipant extends FileBackupParticipant {
  GlobalVariableBackupParticipant(this.documents);

  final Directory documents;

  @override
  BackupSection get section => BackupSection.globalVariables;

  @override
  int get maxFileBytes => VariableFileStore.maxBytes;

  @override
  List<BackupStorageArea> get areas => [
    BackupStorageArea(
      archivePath: VariableFileStore.fileName,
      target: File('${documents.path}/${VariableFileStore.fileName}'),
      isDirectory: false,
    ),
  ];

  @override
  bool accepts(String path) => path == VariableFileStore.fileName;

  @override
  Future<void> validateRecord(Map<String, File> files) async {
    try {
      GlobalVariableMapper.decode(
        await readBackupFile(files.values.single, maxFileBytes),
      );
    } on ChatSessionFailure {
      throw const FormatException('Invalid global variable backup');
    }
  }
}
