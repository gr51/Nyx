// 用真实 ZIP 文件覆盖流式往返、完整索引、哈希及链接和穿越拒绝。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/backup/data/services/backup_archive_codec.dart';
import 'package:nyx/features/backup/data/services/backup_limits.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';

import '../../../../support/backup_fixture.dart';
import '../../../plugins/plugin_package_fixture.dart';

void main() {
  late Directory root;
  final contents = {'sections/personas/nyx-personas.json': utf8.encode('synthetic bytes')};
  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-backup-archive-');
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('file-stream encoder produces a readable indexed archive', () async {
    final snapshot = await Directory('${root.path}/snapshot').create();
    final file = File('${snapshot.path}/${contents.keys.single}');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(contents.values.single);
    final archive = File('${root.path}/backup.zip');
    await BackupArchiveCodec.write(snapshot, archive, backupManifest(contents));
    final stage = Directory('${root.path}/stage');
    final manifest = await BackupArchiveCodec.extract(archive, stage);
    expect(manifest.files.single.byteCount, contents.values.single.length);
    expect(await File('${stage.path}/${contents.keys.single}').readAsBytes(), contents.values.single);
  });

  test('extra, absent or changed indexed files are rejected', () async {
    final manifest = backupManifest(contents);
    final archives = [
      backupZip(contents, extra: [ZipTestEntry('unindexed', [1])]),
      backupZip({}, manifest: manifest),
      backupZip({contents.keys.single: List.filled(contents.values.single.length, 0)}, manifest: manifest),
      backupZip(contents, extra: [ZipTestEntry('../escape', [1])]),
      backupZip(contents, extra: [ZipTestEntry('sections/personas/link', [1], mode: 0xa000)]),
    ];
    for (var i = 0; i < archives.length; i++) {
      final archive = await File('${root.path}/bad-$i.zip').writeAsBytes(archives[i]);
      await expectLater(
        BackupArchiveCodec.extract(archive, Directory('${root.path}/bad-stage-$i')),
        throwsA(isA<BackupFailure>().having((e) => e.kind, 'kind', BackupFailureKind.corrupted)),
      );
    }
  });

  test('unrelated input is classified as not a Nyx backup', () async {
    final source = await File('${root.path}/other').writeAsString('hello');
    await expectLater(
      BackupArchiveCodec.extract(source, Directory('${root.path}/stage')),
      throwsA(isA<BackupFailure>().having((e) => e.kind, 'kind', BackupFailureKind.notBackup)),
    );
  });

  test('entry path limits apply before retaining an untrusted ZIP index', () async {
    for (final path in [
      'sections/personas/${'x' * BackupLimits.pathCharacters}',
      'sections/personas/${List.filled(BackupLimits.pathDepth, 'x').join('/')}',
    ]) {
      final source = await File('${root.path}/long-path.zip').writeAsBytes(
        backupZip(contents, extra: [ZipTestEntry(path, [1])]),
      );
      final stage = Directory('${root.path}/stage');
      await expectLater(BackupArchiveCodec.extract(source, stage), throwsA(
        isA<BackupFailure>().having((error) => error.kind, 'kind', BackupFailureKind.limitExceeded),
      ));
      expect(await stage.exists(), isFalse);
    }
  });
}
