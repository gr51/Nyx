// 为备份清单及 ZIP 测试生成独立的合成文件、索引和固定 UTC 时间。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/features/backup/data/services/backup_manifest_codec.dart';
import 'package:nyx/features/backup/domain/backup_manifest.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';

import '../features/plugins/plugin_package_fixture.dart';

BackupManifest backupManifest(
  Map<String, List<int>> contents, {
  Set<BackupSection>? sections,
  int version = BackupManifest.version,
}) {
  final files = [
    for (final entry in contents.entries)
      BackupFileEntry(
        relativePath: entry.key,
        byteCount: entry.value.length,
        sha256: sha256.convert(entry.value).toString(),
      ),
  ];
  final included = sections ?? {
    for (final path in contents.keys) BackupManifestCodec.sectionOf(path),
  };
  return BackupManifest(
    createdAt: DateTime.utc(2026, 11, 26, 12, 34, 56),
    archiveVersion: version,
    files: files,
    sections: [
      for (final section in included)
        BackupSectionManifest(
          section: section,
          entryCount: files.where((f) => BackupManifestCodec.sectionOf(f.relativePath) == section).length,
          byteCount: files.where((f) => BackupManifestCodec.sectionOf(f.relativePath) == section)
              .fold<int>(0, (sum, f) => sum + f.byteCount),
          files: files.where((f) => BackupManifestCodec.sectionOf(f.relativePath) == section).toList(),
        ),
    ],
  );
}

List<int> backupZip(
  Map<String, List<int>> contents, {
  BackupManifest? manifest,
  List<ZipTestEntry> extra = const [],
}) => testZip([
  ZipTestEntry('manifest.json', BackupManifestCodec.encode(manifest ?? backupManifest(contents))),
  for (final entry in contents.entries) ZipTestEntry(entry.key, entry.value),
  ...extra,
]);

Map<String, dynamic> manifestJson(BackupManifest manifest) =>
    jsonDecode(utf8.decode(BackupManifestCodec.encode(manifest))) as Map<String, dynamic>;
