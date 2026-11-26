// 严格编解码备份清单并核对分区统计、完整文件索引和路径白名单。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/core/storage/safe_zip_index.dart';
import 'package:nyx/core/storage/strict_json.dart';
import '../../domain/backup_failure.dart';
import '../../domain/backup_manifest.dart';
import '../../domain/backup_section.dart';
import 'backup_limits.dart';

abstract final class BackupManifestCodec {
  static BackupSection sectionOf(String path) {
    if (path.length > BackupLimits.pathCharacters) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
    checkSafeArchivePath(path);
    final parts = path.split('/');
    if (parts.length > BackupLimits.pathDepth) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
    if (parts.length < 3 || parts.first != 'sections') {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
    final section = BackupSection.values.where((s) => s.name == parts[1]).firstOrNull;
    if (section == null) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
    return section;
  }

  static Uint8List encode(BackupManifest manifest) {
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'format': BackupManifest.format,
      'version': BackupManifest.version,
      'createdAt': manifest.createdAt.toUtc().toIso8601String(),
      'sections': [for (final s in manifest.sections) {
        'name': s.section.name, 'entryCount': s.entryCount, 'byteCount': s.byteCount,
      }],
      'files': [for (final f in manifest.files) {
        'path': f.relativePath, 'bytes': f.byteCount, 'sha256': f.sha256,
      }],
    })));
    decode(bytes);
    return bytes;
  }

  static BackupManifest decode(List<int> bytes) {
    if (bytes.length > BackupLimits.manifestBytes) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
    try {
      final raw = decodeStrictJson(bytes, maxBytes: BackupLimits.manifestBytes);
      if (raw is! Map || raw['format'] != BackupManifest.format) {
        throw const BackupFailure(BackupFailureKind.notBackup);
      }
      if (raw['version'] is int && (raw['version'] as int) > BackupManifest.version) {
        throw const BackupFailure(BackupFailureKind.versionTooNew);
      }
      final root = strictObject(raw, {'format', 'version', 'createdAt', 'sections', 'files'});
      if (root['version'] is! int || root['version'] != BackupManifest.version ||
          root['createdAt'] is! String || (root['createdAt'] as String).length > 32) {
        throw const FormatException();
      }
      final time = DateTime.parse(root['createdAt'] as String);
      if (!time.isUtc || time.toIso8601String() != root['createdAt']) {
        throw const FormatException();
      }
      final rawFiles = root['files'];
      final rawSections = root['sections'];
      if (rawFiles is! List || rawSections is! List || rawSections.isEmpty ||
          rawSections.length > BackupSection.values.length) {
        throw const FormatException();
      }
      if (rawFiles.length > BackupLimits.files) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      final paths = <String>{};
      final files = <BackupFileEntry>[];
      var total = 0;
      for (final rawFile in rawFiles) {
        final f = strictObject(rawFile, {'path', 'bytes', 'sha256'});
        if (f['path'] is! String || f['bytes'] is! int || f['sha256'] is! String) {
          throw const FormatException();
        }
        final path = f['path'] as String;
        sectionOf(path);
        final size = f['bytes'] as int;
        if (size < 0 ||
            path.length > BackupLimits.pathCharacters ||
            !paths.add(path.toLowerCase()) ||
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(f['sha256'] as String)) {
          throw const FormatException();
        }
        total += size;
        if (size > BackupLimits.fileBytes || total > BackupLimits.totalBytes) {
          throw const BackupFailure(BackupFailureKind.limitExceeded);
        }
        files.add(BackupFileEntry(relativePath: path, byteCount: size, sha256: f['sha256'] as String));
      }
      final sections = <BackupSectionManifest>[];
      final seen = <BackupSection>{};
      for (final rawSection in rawSections) {
        final s = strictObject(rawSection, {'name', 'entryCount', 'byteCount'});
        final section = BackupSection.values.where((v) => v.name == s['name']).firstOrNull;
        if (section == null || !seen.add(section) || s['entryCount'] is! int || s['byteCount'] is! int) {
          throw const FormatException();
        }
        final members = files.where((f) => sectionOf(f.relativePath) == section).toList();
        final size = members.fold<int>(0, (sum, f) => sum + f.byteCount);
        if (s['entryCount'] != members.length || s['byteCount'] != size) {
          throw const FormatException();
        }
        sections.add(BackupSectionManifest(section: section, entryCount: members.length, byteCount: size, files: members));
      }
      if (files.any((f) => !seen.contains(sectionOf(f.relativePath)))) {
        throw const FormatException();
      }
      for (final path in paths) {
        var at = path.indexOf('/');
        while (at >= 0) {
          if (paths.contains(path.substring(0, at))) {
            throw const FormatException();
          }
          at = path.indexOf('/', at + 1);
        }
      }
      return BackupManifest(createdAt: time, sections: sections, files: files);
    } on BackupFailure {
      rethrow;
    } catch (_) {
      throw const BackupFailure(BackupFailureKind.corrupted);
    }
  }
}
