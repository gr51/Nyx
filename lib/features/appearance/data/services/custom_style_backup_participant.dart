// 对已保存的受限气泡 CSS 执行原生解析，并以独立分区发布及回滚。
import 'dart:convert';
import 'dart:io';

import 'package:nyx/core/storage/backup_section.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';

import '../../domain/models/custom_bubble_style.dart';
import '../repositories/local_custom_style_repository.dart';

final class CustomStyleBackupParticipant extends FileBackupParticipant {
  CustomStyleBackupParticipant(this.support);

  static const fileName = LocalCustomStyleRepository.fileName;
  final Directory support;

  @override
  BackupSection get section => BackupSection.customStyles;

  @override
  int get maxFileBytes => CustomStyleDocument.maxSourceLength;

  @override
  List<BackupStorageArea> get areas => [
    BackupStorageArea(
      archivePath: fileName,
      target: File('${support.path}/$fileName'),
      isDirectory: false,
    ),
  ];

  @override
  bool accepts(String path) => path == fileName;

  @override
  Future<void> validateRecord(Map<String, File> files) async {
    CustomStyleDocument.parse(
      ascii.decode(await readBackupFile(files.values.single, maxFileBytes)),
    );
  }
}
