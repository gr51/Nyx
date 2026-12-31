// 将已选备份分区按清单校验后复制到永久恢复暂存区，拒绝链接及凭据输入。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/model_settings/data/services/model_backup_participant.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_exchange.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';

import '../../domain/backup_failure.dart';
import '../../domain/backup_manifest.dart';
import '../../domain/backup_section.dart';
import '../services/backup_limits.dart';
import '../services/backup_manifest_codec.dart';

Future<ModelConfiguration?> copySelectedRestoreStage({
  required Directory source,
  required Directory destination,
  required BackupManifest manifest,
  required Set<BackupSection> sections,
}) async {
  await _requireDirectory(source);
  await _requireDirectory(destination);
  var fileCount = 0;
  var byteCount = 0;
  ModelConfiguration? modelBackup;
  final seen = <String>{};
  for (final section in manifest.sections) {
    if (!sections.contains(section.section)) continue;
    final prefix = 'sections/${section.section.name}';
    await _directoryAt(source, prefix, create: false);
    await _directoryAt(destination, prefix, create: true);
    for (final entry in section.files) {
      final path = entry.relativePath;
      if (BackupManifestCodec.sectionOf(path) != section.section ||
          !seen.add(path.toLowerCase())) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      if (++fileCount > BackupLimits.files) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      final segments = path.split('/');
      final parent = segments.take(segments.length - 1).join('/');
      await _directoryAt(source, parent, create: false);
      final bytes = await readBackupFile(
        File('${source.path}/$path'),
        BackupLimits.fileBytes,
      );
      byteCount += bytes.length;
      if (byteCount > BackupLimits.totalBytes) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      if (bytes.length != entry.byteCount ||
          sha256.convert(bytes).toString() != entry.sha256) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      List<int> stagedBytes = bytes;
      // 模型交换解析会剔除私有请求体字段；永久暂存只写净化后的交换格式。
      if (section.section == BackupSection.models) {
        if (path != '$prefix/${ModelBackupParticipant.fileName}') {
          throw const BackupFailure(BackupFailureKind.corrupted);
        }
        try {
          final parsed = ModelConfigurationExchange.parseBackup(bytes);
          stagedBytes = utf8.encode(ModelConfigurationExchange.encodeBackup(parsed));
          modelBackup = parsed;
        } on ModelConfigurationExchangeLimit {
          throw const BackupFailure(BackupFailureKind.limitExceeded);
        } catch (_) {
          throw const BackupFailure(BackupFailureKind.corrupted);
        }
      }
      await _directoryAt(destination, parent, create: true);
      final target = File('${destination.path}/$path');
      if (await FileSystemEntity.type(target.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      await target.writeAsBytes(stagedBytes, flush: true);
    }
  }
  if (sections.contains(BackupSection.models) && modelBackup == null) {
    throw const BackupFailure(BackupFailureKind.corrupted);
  }
  return modelBackup;
}

Future<void> _directoryAt(
  Directory root,
  String relative, {
  required bool create,
}) async {
  var current = root;
  for (final segment in relative.split('/')) {
    current = Directory('${current.path}/$segment');
    final type = await FileSystemEntity.type(current.path, followLinks: false);
    if (type == FileSystemEntityType.notFound && create) {
      await current.create();
    } else if (type != FileSystemEntityType.directory) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
  }
}

Future<void> _requireDirectory(Directory directory) async {
  if (await FileSystemEntity.type(directory.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const BackupFailure(BackupFailureKind.corrupted);
  }
}
