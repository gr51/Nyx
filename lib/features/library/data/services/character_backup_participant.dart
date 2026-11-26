// 校验并备份导入角色卡、头像和整理侧车，排除删除标记与内置角色。
import 'dart:io';

import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import 'character_card_decoder.dart';
import 'character_organization_mapper.dart';
import 'png_character_metadata.dart';

final class CharacterBackupParticipant extends FileBackupParticipant {
  CharacterBackupParticipant(this.documents);
  final Directory documents;
  static final _id = RegExp(r'^(import-[0-9a-f]{64}|[0-9a-f]{32})$');
  static const _organization = 'nyx-character-organization.json';
  @override
  BackupSection get section => BackupSection.characters;
  @override
  List<BackupStorageArea> get areas => [
    BackupStorageArea(archivePath: 'characters-v1', target: Directory('${documents.path}/characters-v1'), isDirectory: true),
    BackupStorageArea(archivePath: _organization, target: File('${documents.path}/$_organization'), isDirectory: false),
  ];
  @override
  bool accepts(String path) {
    final parts = path.split('/');
    return path == _organization || (parts.length == 3 && parts[0] == 'characters-v1' &&
      _id.hasMatch(parts[1]) && const {'card.json', 'portrait.png'}.contains(parts[2]));
  }
  @override
  String recordKey(String path) => path == _organization ? path : path.substring(0, path.lastIndexOf('/'));
  @override
  Future<bool> shouldCollect(Map<String, File> files) async {
    if (files.containsKey(_organization)) {
      return true;
    }
    final marker = File('${files.values.first.parent.path}/library-removal.json');
    final type = await FileSystemEntity.type(marker.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      return true;
    }
    final bytes = await readBackupFile(marker, 1);
    if (bytes.length != 1 || (bytes.single != 48 && bytes.single != 49)) {
      throw const FormatException('Invalid character removal marker');
    }
    return bytes.single == 48;
  }
  @override
  Future<void> validateRecord(Map<String, File> files) async {
    try {
      await _validateRecord(files);
    } on CharacterImportException catch (error) {
      if (error.issue == CharacterImportIssue.fileTooLarge) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      rethrow;
    }
  }
  Future<void> _validateRecord(Map<String, File> files) async {
    if (files[_organization] case final file?) {
      CharacterOrganizationMapper.decode(await readBackupJsonFile(file, CharacterOrganizationMapper.maxBytes));
      return;
    }
    final prefix = recordKey(files.keys.first);
    final card = files['$prefix/card.json'];
    if (card == null) {
      throw const FormatException('Missing character document');
    }
    decodeCharacterDocument(await readBackupJsonFile(card, maxCardDocumentBytes), id: prefix.split('/').last);
    if (files['$prefix/portrait.png'] case final portrait?) {
      inspectCharacterPng(await readBackupFile(portrait, maxCardFileBytes), readMetadata: false);
    }
  }
}
