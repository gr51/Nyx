// 校验全局外观及不可变背景资产，并整体替换外观分区。
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:nyx/core/platform/bounded_raster_image.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/library/data/services/png_character_metadata.dart';
import 'appearance_defaults_mapper.dart';
import 'background_image_mapper.dart';

final class AppearanceBackupParticipant extends FileBackupParticipant {
  AppearanceBackupParticipant(this.documents, this.support);
  final Directory documents, support;
  static final _asset = RegExp(r'^background-images-v1/background-[0-9a-f]{64}\.png$');
  @override
  BackupSection get section => BackupSection.appearance;
  @override
  List<BackupStorageArea> get areas => [
    for (final name in ['nyx-appearance.json', 'nyx-background-image.json'])
      BackupStorageArea(archivePath: name, target: File('${documents.path}/$name'), isDirectory: false),
    BackupStorageArea(archivePath: 'background-images-v1', target: Directory('${support.path}/background-images-v1'), isDirectory: true),
  ];
  @override
  bool accepts(String path) => path == 'nyx-appearance.json' || path == 'nyx-background-image.json' || _asset.hasMatch(path);
  @override
  Future<void> validateRecord(Map<String, File> files) async {
    try {
      await _validateRecord(files);
    } on RasterImageTooLarge {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
  }
  Future<void> _validateRecord(Map<String, File> files) async {
    final path = files.keys.single;
    final file = files.values.single;
    if (path == 'nyx-appearance.json') {
      AppearanceDefaultsMapper.decode(await readBackupJsonFile(file, AppearanceDefaultsMapper.maxBytes));
    } else if (path == 'nyx-background-image.json') {
      BackgroundImageMapper.decodeDefault(await readBackupJsonFile(file, BackgroundImageMapper.maxDocumentBytes));
    } else {
      final bytes = await readBackupFile(file, BoundedRasterImage.maxBytes);
      BoundedRasterImage.validateStoredPng(bytes);
      inspectCharacterPng(bytes, readMetadata: false);
      if (path != 'background-images-v1/background-${sha256.convert(bytes)}.png') {
        throw const FormatException('Background asset digest mismatch');
      }
    }
  }
  @override
  Future<void> validateReferences(Map<String, File> files) async {
    if (files['nyx-background-image.json'] case final file?) {
      final selection = BackgroundImageMapper.decodeDefault(await readBackupFile(file, BackgroundImageMapper.maxDocumentBytes));
      if (selection.asset case final asset?) {
        if (!files.containsKey('background-images-v1/${asset.id}')) {
          throw const FormatException('Missing default background');
        }
      }
    }
  }
  @override
  Future<BackupCollection> collect(Directory sectionRoot) async {
    final result = await super.collect(sectionRoot);
    final files = {for (final f in result.files) f.relativePath: File('${sectionRoot.path}/${f.relativePath}')};
    try {
      await validateReferences(files);
      return result;
    } on FormatException {
      await files['nyx-background-image.json']?.delete();
      return BackupCollection(files: result.files.where((f) => f.relativePath != 'nyx-background-image.json').toList(),
        skippedEntries: result.skippedEntries + 1);
    }
  }
}
