// 校验全局外观及不可变背景资产，并整体替换外观分区。
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:nyx/core/platform/bounded_raster_image.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/library/data/services/png_character_metadata.dart';
import '../repositories/local_appearance_repository.dart';
import '../repositories/local_background_image_repository.dart';
import 'appearance_defaults_mapper.dart';
import 'background_image_mapper.dart';
import 'background_image_store.dart';

final class AppearanceBackupParticipant extends FileBackupParticipant {
  AppearanceBackupParticipant(this.documents, this.support);
  final Directory documents, support;
  static const _defaults = LocalAppearanceRepository.fileName;
  static const _selection = LocalBackgroundImageRepository.fileName;
  static const _assets = BackgroundImageStore.directoryName;
  static final _asset = RegExp('^$_assets/' r'background-[0-9a-f]{64}\.png$');
  @override
  BackupSection get section => BackupSection.appearance;
  @override
  List<BackupStorageArea> get areas => areasFor(documents, support);

  static List<BackupStorageArea> areasFor(Directory? documents, Directory? support) => [
    if (documents != null)
      for (final name in [_defaults, _selection])
        BackupStorageArea(archivePath: name, target: File('${documents.path}/$name'), isDirectory: false),
    if (support != null)
      BackupStorageArea(archivePath: _assets, target: Directory('${support.path}/$_assets'), isDirectory: true),
  ];
  @override
  bool accepts(String path) => path == _defaults || path == _selection || _asset.hasMatch(path);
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
    if (path == _defaults) {
      AppearanceDefaultsMapper.decode(await readBackupJsonFile(file, AppearanceDefaultsMapper.maxBytes));
    } else if (path == _selection) {
      BackgroundImageMapper.decodeDefault(await readBackupJsonFile(file, BackgroundImageMapper.maxDocumentBytes));
    } else {
      final bytes = await readBackupFile(file, BoundedRasterImage.maxBytes);
      BoundedRasterImage.validateStoredPng(bytes);
      inspectCharacterPng(bytes, readMetadata: false);
      if (path != '$_assets/background-${sha256.convert(bytes)}.png') {
        throw const FormatException('Background asset digest mismatch');
      }
    }
  }
  @override
  Future<void> validateReferences(Map<String, File> files) async {
    if (files[_selection] case final file?) {
      final selection = BackgroundImageMapper.decodeDefault(await readBackupFile(file, BackgroundImageMapper.maxDocumentBytes));
      if (selection.asset case final asset?) {
        if (!files.containsKey('$_assets/${asset.id}')) {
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
      await files[_selection]?.delete();
      return BackupCollection(files: result.files.where((f) => f.relativePath != _selection).toList(),
        skippedEntries: result.skippedEntries + 1);
    }
  }
}
