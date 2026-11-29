// 验证备份清单严格字段、版本分类、文件集合统计和安全路径。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/backup/data/services/backup_limits.dart';
import 'package:nyx/features/backup/data/services/backup_manifest_codec.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/backup/domain/backup_manifest.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';

import '../../../../support/backup_fixture.dart';

Matcher _fails(BackupFailureKind kind) =>
    throwsA(isA<BackupFailure>().having((e) => e.kind, 'kind', kind));

void main() {
  final manifest = backupManifest({
    'sections/personas/nyx-personas.json': utf8.encode('{}'),
  });
  final legacyManifest = backupManifest({
    'sections/personas/nyx-personas.json': utf8.encode('{}'),
  }, version: 1);
  List<int> encode(Map<String, dynamic> value) =>
      utf8.encode(jsonEncode(value));

  test('retired compatibility bytes roundtrip but never become selectable sections', () {
    final raw = manifestJson(legacyManifest);
    final retiredBytes = utf8.encode('{"opaque":"old metadata"}');
    (raw['files'] as List).add({
      'path': 'sections/compatibility/opaque.json',
      'bytes': retiredBytes.length,
      'sha256': sha256.convert(retiredBytes).toString(),
    });
    (raw['sections'] as List).add({
      'name': 'compatibility',
      'entryCount': 1,
      'byteCount': retiredBytes.length,
    });
    final decoded = BackupManifestCodec.decode(encode(raw));
    expect(decoded.archiveVersion, 1);
    expect(decoded.containsRetiredCompatibility, isTrue);
    expect(decoded.sections.map((section) => section.section), [
      BackupSection.personas,
    ]);
    expect(decoded.files.map((file) => file.relativePath), [
      'sections/personas/nyx-personas.json',
      'sections/compatibility/opaque.json',
    ]);
    expect(decoded.files.last.sha256, sha256.convert(retiredBytes).toString());
    final roundtrip = BackupManifestCodec.decode(
      BackupManifestCodec.encode(decoded),
    );
    expect(roundtrip.archiveVersion, 1);
    expect(roundtrip.containsRetiredCompatibility, isTrue);
    expect(roundtrip.files.last.sha256, decoded.files.last.sha256);
    expect(roundtrip.sections.map((section) => section.section), [
      BackupSection.personas,
    ]);
    expect(
      () => BackupManifestCodec.sectionOf('sections/compatibility/opaque.json'),
      _fails(BackupFailureKind.corrupted),
    );
  });

  test(
    'empty retired compatibility section roundtrips only as inert marker',
    () {
      final raw = manifestJson(legacyManifest);
      (raw['sections'] as List).add({
        'name': 'compatibility',
        'entryCount': 0,
        'byteCount': 0,
      });
      final decoded = BackupManifestCodec.decode(encode(raw));
      expect(decoded.containsRetiredCompatibility, isTrue);
      expect(decoded.files, hasLength(1));
      expect(decoded.sections.map((section) => section.section), [
        BackupSection.personas,
      ]);
      expect(
        BackupManifestCodec.decode(BackupManifestCodec.encode(decoded))
            .containsRetiredCompatibility,
        isTrue,
      );
    },
  );

  test('retired section statistics, names, and file coverage stay strict', () {
    final wrongBytes = manifestJson(manifest);
    (wrongBytes['files'] as List).add({
      'path': 'sections/compatibility/opaque.json',
      'bytes': 2,
      'sha256': '0' * 64,
    });
    (wrongBytes['sections'] as List).add({
      'name': 'compatibility',
      'entryCount': 1,
      'byteCount': 1,
    });
    final duplicate = manifestJson(manifest);
    for (var i = 0; i < 2; i++) {
      (duplicate['sections'] as List).add({
        'name': 'compatibility',
        'entryCount': 0,
        'byteCount': 0,
      });
    }
    final caseVariant = manifestJson(manifest)
      ..['sections'] = [
        ...manifestJson(manifest)['sections'],
        {'name': 'Compatibility', 'entryCount': 0, 'byteCount': 0},
      ];
    final unlisted = manifestJson(manifest);
    (unlisted['files'] as List).add({
      'path': 'sections/compatibility/opaque.json',
      'bytes': 1,
      'sha256': '0' * 64,
    });
    for (final invalid in [wrongBytes, duplicate, caseVariant, unlisted]) {
      expect(
        () => BackupManifestCodec.decode(encode(invalid)),
        _fails(BackupFailureKind.corrupted),
      );
    }
  });

  test(
    'all supported sections plus one retired section fit the section bound',
    () {
      final raw = manifestJson(manifest);
      final records = <Map<String, Object?>>[];
      for (final section in BackupSection.values) {
        final members = (raw['files'] as List)
            .where(
              (file) => (file as Map)['path'].toString().startsWith(
                'sections/${section.name}/',
              ),
            )
            .toList();
        records.add({
          'name': section.name,
          'entryCount': members.length,
          'byteCount': members.fold<int>(
            0,
            (sum, file) => sum + ((file as Map)['bytes'] as int),
          ),
        });
      }
      records.add({'name': 'compatibility', 'entryCount': 0, 'byteCount': 0});
      raw['sections'] = records;
      final decoded = BackupManifestCodec.decode(encode(raw));
      expect(decoded.containsRetiredCompatibility, isTrue);
      expect(decoded.sections, hasLength(BackupSection.values.length));
      expect(
        BackupManifestCodec.decode(BackupManifestCodec.encode(decoded))
            .containsRetiredCompatibility,
        isTrue,
      );
    },
  );

  test(
    'retired path traversal, collisions, and oversized descriptors are refused',
    () {
      final invalidRetiredPath = manifestJson(manifest);
      (invalidRetiredPath['files'] as List).add({
        'path': 'sections/compatibility/../secret',
        'bytes': 1,
        'sha256': '0' * 64,
      });
      (invalidRetiredPath['sections'] as List).add({
        'name': 'compatibility',
        'entryCount': 1,
        'byteCount': 1,
      });
      final caseCollision = manifestJson(manifest);
      for (final path in [
        'sections/compatibility/a',
        'sections/compatibility/A',
      ]) {
        (caseCollision['files'] as List).add({
          'path': path,
          'bytes': 1,
          'sha256': '0' * 64,
        });
      }
      (caseCollision['sections'] as List).add({
        'name': 'compatibility',
        'entryCount': 2,
        'byteCount': 2,
      });
      final prefixCollision = manifestJson(manifest);
      for (final path in [
        'sections/compatibility/a',
        'sections/compatibility/a/b',
      ]) {
        (prefixCollision['files'] as List).add({
          'path': path,
          'bytes': 1,
          'sha256': '0' * 64,
        });
      }
      (prefixCollision['sections'] as List).add({
        'name': 'compatibility',
        'entryCount': 2,
        'byteCount': 2,
      });
      final oversized = manifestJson(manifest);
      (oversized['files'] as List).add({
        'path': 'sections/compatibility/large',
        'bytes': BackupLimits.fileBytes + 1,
        'sha256': '0' * 64,
      });
      (oversized['sections'] as List).add({
        'name': 'compatibility',
        'entryCount': 1,
        'byteCount': BackupLimits.fileBytes + 1,
      });
      for (final raw in [invalidRetiredPath, caseCollision, prefixCollision]) {
        expect(
          () => BackupManifestCodec.decode(encode(raw)),
          _fails(BackupFailureKind.corrupted),
        );
      }
      expect(
        () => BackupManifestCodec.decode(encode(oversized)),
        _fails(BackupFailureKind.limitExceeded),
      );
    },
  );

  test('roundtrip includes exact counts and UTC timestamp', () {
    final decoded = BackupManifestCodec.decode(
      BackupManifestCodec.encode(manifest),
    );
    expect(decoded.createdAt, manifest.createdAt);
    expect(decoded.sections.single.section, BackupSection.personas);
    expect(decoded.sections.single.entryCount, 1);
    expect(decoded.sections.single.byteCount, 2);
    expect(decoded.files.single.sha256, manifest.files.single.sha256);
  });

  test('format and future versions have distinct failure categories', () {
    final other = manifestJson(manifest)..['format'] = 'other';
    expect(
      () => BackupManifestCodec.decode(encode(other)),
      _fails(BackupFailureKind.notBackup),
    );
    final newer = manifestJson(manifest)
      ..['version'] = BackupManifest.version + 1;
    expect(
      () => BackupManifestCodec.decode(encode(newer)),
      _fails(BackupFailureKind.versionTooNew),
    );
  });

  test('unknown fields, mismatched statistics and duplicate files fail', () {
    final extra = manifestJson(manifest)..['unknown'] = null;
    final mismatch = manifestJson(manifest);
    (mismatch['sections'] as List).first['byteCount'] = 3;
    final duplicate = manifestJson(manifest);
    (duplicate['files'] as List).add((duplicate['files'] as List).first);
    for (final raw in [extra, mismatch, duplicate]) {
      expect(
        () => BackupManifestCodec.decode(encode(raw)),
        _fails(BackupFailureKind.corrupted),
      );
    }
  });

  test('unsafe and unknown-section paths fail before staging', () {
    for (final path in [
      'sections/personas/../secret',
      'sections/unknown/a',
      '/sections/personas/a',
      r'sections/personas/a\b',
    ]) {
      final raw = manifestJson(manifest);
      (raw['files'] as List).first['path'] = path;
      expect(
        () => BackupManifestCodec.decode(encode(raw)),
        _fails(BackupFailureKind.corrupted),
      );
    }
  });

  test('an explicitly present empty partition is valid', () {
    final empty = backupManifest({}, sections: {BackupSection.sessions});
    expect(
      BackupManifestCodec.decode(BackupManifestCodec.encode(empty))
          .sections
          .single
          .entryCount,
      0,
    );
  });

  test('legacy version keeps all original sections including explicit empties', () {
    const original = {
      BackupSection.characters,
      BackupSection.personas,
      BackupSection.sessions,
      BackupSection.resources,
      BackupSection.appearance,
      BackupSection.models,
      BackupSection.plugins,
      BackupSection.tables,
      BackupSection.rules,
    };
    final legacy = backupManifest({
      'sections/personas/nyx-personas.json': utf8.encode('{}'),
    }, sections: original, version: 1);
    final decoded = BackupManifestCodec.decode(
      BackupManifestCodec.encode(legacy),
    );
    expect(decoded.archiveVersion, 1);
    expect(decoded.sections.map((section) => section.section).toSet(), original);
    expect(decoded.files, hasLength(1));
  });

  for (final section in const [
    BackupSection.cardStorage,
    BackupSection.memory,
    BackupSection.globalVariables,
    BackupSection.customStyles,
  ]) {
    test('${section.name} requires v2 even when its section is empty', () {
      for (final populated in [false, true]) {
        final current = backupManifest(
          {if (populated) 'sections/${section.name}/record': utf8.encode('{}')},
          sections: {section},
        );
        final decoded = BackupManifestCodec.decode(
          BackupManifestCodec.encode(current),
        );
        expect(decoded.archiveVersion, 2);
        expect(decoded.sections.single.section, section);
        expect(decoded.sections.single.entryCount, populated ? 1 : 0);
        final legacy = manifestJson(current)..['version'] = 1;
        expect(
          () => BackupManifestCodec.decode(encode(legacy)),
          _fails(BackupFailureKind.corrupted),
        );
      }
    });
  }

  test(
    'tables and rules partitions roundtrip with entries and explicit empties',
    () {
      final manifestWithNewSections = backupManifest(
        {
          'sections/tables/table-one.json': utf8.encode('{"table":1}'),
          'sections/rules/rule-one.json': utf8.encode('{"rule":1}'),
        },
        sections: {BackupSection.tables, BackupSection.rules},
      );
      final decoded = BackupManifestCodec.decode(
        BackupManifestCodec.encode(manifestWithNewSections),
      );
      expect(decoded.sections.map((section) => section.section), [
        BackupSection.tables,
        BackupSection.rules,
      ]);
      expect(decoded.sections.map((section) => section.entryCount), [1, 1]);

      final empty = backupManifest(
        {},
        sections: {BackupSection.tables, BackupSection.rules},
      );
      final emptyDecoded = BackupManifestCodec.decode(
        BackupManifestCodec.encode(empty),
      );
      expect(emptyDecoded.sections.map((section) => section.section), [
        BackupSection.tables,
        BackupSection.rules,
      ]);
      expect(emptyDecoded.sections.map((section) => section.entryCount), [
        0,
        0,
      ]);
    },
  );

  test('overly deep paths are refused before creating directories', () {
    final raw = manifestJson(manifest);
    (raw['files'] as List).first['path'] =
        'sections/personas/${List.filled(31, 'a').join('/')}';
    expect(
      () => BackupManifestCodec.decode(encode(raw)),
      _fails(BackupFailureKind.limitExceeded),
    );
  });
}
