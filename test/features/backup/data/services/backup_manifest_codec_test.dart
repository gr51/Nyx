// 验证备份清单严格字段、版本分类、文件集合统计和安全路径。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/backup/data/services/backup_manifest_codec.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';

import '../../../../support/backup_fixture.dart';

Matcher _fails(BackupFailureKind kind) => throwsA(
  isA<BackupFailure>().having((e) => e.kind, 'kind', kind),
);

void main() {
  final manifest = backupManifest({'sections/personas/nyx-personas.json': utf8.encode('{}')});
  List<int> encode(Map<String, dynamic> value) => utf8.encode(jsonEncode(value));

  test('roundtrip includes exact counts and UTC timestamp', () {
    final decoded = BackupManifestCodec.decode(BackupManifestCodec.encode(manifest));
    expect(decoded.createdAt, manifest.createdAt);
    expect(decoded.sections.single.section, BackupSection.personas);
    expect(decoded.sections.single.entryCount, 1);
    expect(decoded.sections.single.byteCount, 2);
    expect(decoded.files.single.sha256, manifest.files.single.sha256);
  });

  test('format and future versions have distinct failure categories', () {
    final other = manifestJson(manifest)..['format'] = 'other';
    expect(() => BackupManifestCodec.decode(encode(other)), _fails(BackupFailureKind.notBackup));
    final newer = manifestJson(manifest)..['version'] = 2;
    expect(() => BackupManifestCodec.decode(encode(newer)), _fails(BackupFailureKind.versionTooNew));
  });

  test('unknown fields, mismatched statistics and duplicate files fail', () {
    final extra = manifestJson(manifest)..['unknown'] = null;
    final mismatch = manifestJson(manifest);
    (mismatch['sections'] as List).first['byteCount'] = 3;
    final duplicate = manifestJson(manifest);
    (duplicate['files'] as List).add((duplicate['files'] as List).first);
    for (final raw in [extra, mismatch, duplicate]) {
      expect(() => BackupManifestCodec.decode(encode(raw)), _fails(BackupFailureKind.corrupted));
    }
  });

  test('unsafe and unknown-section paths fail before staging', () {
    for (final path in [
      'sections/personas/../secret', 'sections/unknown/a',
      '/sections/personas/a', r'sections/personas/a\b',
    ]) {
      final raw = manifestJson(manifest);
      (raw['files'] as List).first['path'] = path;
      expect(() => BackupManifestCodec.decode(encode(raw)), _fails(BackupFailureKind.corrupted));
    }
  });

  test('an explicitly present empty partition is valid', () {
    final empty = backupManifest({}, sections: {BackupSection.sessions});
    expect(BackupManifestCodec.decode(BackupManifestCodec.encode(empty)).sections.single.entryCount, 0);
  });

  test('overly deep paths are refused before creating directories', () {
    final raw = manifestJson(manifest);
    (raw['files'] as List).first['path'] =
        'sections/personas/${List.filled(31, 'a').join('/')}';
    expect(() => BackupManifestCodec.decode(encode(raw)), _fails(BackupFailureKind.limitExceeded));
  });
}
