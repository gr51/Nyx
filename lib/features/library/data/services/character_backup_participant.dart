// 校验并备份角色卡、头像、被动素材和原生脚本快照，排除已删除和内置角色。
import 'dart:io';

import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import '../repositories/local_character_repository.dart';
import 'character_card_decoder.dart';
import 'character_native_script_document.dart';
import 'character_offline_assets.dart';
import 'character_organization_mapper.dart';
import 'png_character_metadata.dart';

final class CharacterBackupParticipant extends FileBackupParticipant {
  CharacterBackupParticipant(this.documents);
  final Directory documents;
  static final _id = RegExp(r'^(import-[0-9a-f]{64}|[0-9a-f]{32})$');
  static const _organization = LocalCharacterRepository.organizationFileName;
  static const _characters = LocalCharacterRepository.directoryName;
  @override
  BackupSection get section => BackupSection.characters;
  @override
  int get maxFileBytes => CharacterNativeScriptDocument.maxDocumentBytes;
  @override
  List<BackupStorageArea> get areas => [
    BackupStorageArea(archivePath: _characters, target: Directory('${documents.path}/$_characters'), isDirectory: true),
    BackupStorageArea(archivePath: _organization, target: File('${documents.path}/$_organization'), isDirectory: false),
  ];
  @override
  bool accepts(String path) {
    final parts = path.split('/');
    return path == _organization ||
        (parts.length == 3 &&
            parts[0] == _characters &&
            _id.stringMatch(parts[1]) == parts[1] &&
            (parts[2] == 'card.json' ||
                parts[2] == characterOfflinePortraitName ||
                parts[2] == CharacterOfflineAssetDocument.fileName ||
                parts[2] == CharacterNativeScriptDocument.fileName));
  }
  @override
  String recordKey(String path) => path == _organization ? path : path.substring(0, path.lastIndexOf('/'));
  @override
  Future<bool> shouldCollect(Map<String, File> files) async {
    if (files.containsKey(_organization)) {
      return true;
    }
    final marker = File('${files.values.first.parent.path}/${LocalCharacterRepository.removalFileName}');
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
    } on NyxCardScriptLimitException {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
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
    final source = await readBackupJsonFile(card, maxCardDocumentBytes);
    decodeCharacterDocument(source, id: prefix.split('/').last);
    if (files['$prefix/$characterOfflinePortraitName'] case final portrait?) {
      inspectCharacterPng(
        await readBackupFile(portrait, maxCardFileBytes),
        readMetadata: false,
      );
    }
    if (files['$prefix/${CharacterOfflineAssetDocument.fileName}'] case final assets?) {
      CharacterOfflineAssetDocument.decode(
        await readBackupFile(assets, CharacterOfflineAssetDocument.maxDocumentBytes),
        source,
      );
    }
    final script = CharacterNativeScriptDocument.blueprintOf(source);
    final scriptFile = files['$prefix/${CharacterNativeScriptDocument.fileName}'];
    if (scriptFile != null) {
      CharacterNativeScriptDocument.decode(
        await readBackupFile(scriptFile, CharacterNativeScriptDocument.maxDocumentBytes),
        source,
      );
    } else if (script != null) {
      throw const FormatException('Missing native script files');
    }
  }
}
