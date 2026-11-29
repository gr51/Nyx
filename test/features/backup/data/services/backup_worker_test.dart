// 验证后台消息协议、空分区索引与分区发布回滚在实际 isolate 中可组合使用。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/backup/data/services/backup_manifest_codec.dart';
import 'package:nyx/features/backup/data/services/backup_worker.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';

import '../../../../support/backup_fixture.dart';
import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('legacy retired bytes survive isolate extraction while sessions restore normally', () async {
    final root = await Directory.systemTemp.createTemp(
      'nyx-backup-retired-worker-',
    );
    BackupWorkerClient? worker;
    try {
      final docs = await Directory('${root.path}/documents').create();
      final support = await Directory('${root.path}/support').create();
      final cache = await Directory('${root.path}/cache').create();
      final session = storageSnapshot(id: 'session-retired');
      final sessionPath =
          'sections/sessions/chat-sessions-v1/${session.id}.json';
      const retiredPath = 'sections/compatibility/opaque.json';
      final retiredBytes = utf8.encode('legacy-only inert bytes');
      final contents = <String, List<int>>{
        sessionPath: ChatSessionMapper.encodeBytes(session),
        retiredPath: retiredBytes,
      };
      final raw = manifestJson(
        backupManifest({sessionPath: contents[sessionPath]!}, version: 1),
      );
      (raw['files'] as List).add({
        'path': retiredPath,
        'bytes': retiredBytes.length,
        'sha256': sha256.convert(retiredBytes).toString(),
      });
      (raw['sections'] as List).add({
        'name': 'compatibility',
        'entryCount': 1,
        'byteCount': retiredBytes.length,
      });
      final manifest = BackupManifestCodec.decode(utf8.encode(jsonEncode(raw)));
      final archive = File('${root.path}/legacy.zip')
        ..writeAsBytesSync(backupZip(contents, manifest: manifest));
      final stage = '${root.path}/stage';
      worker = await BackupWorkerClient.start(
        BackupPaths(
          documents: docs.path,
          support: support.path,
          cache: cache.path,
        ),
      );
      final extracted = await worker.extract(archive.path, stage);
      expect(extracted.archiveVersion, 1);
      expect(extracted.containsRetiredCompatibility, isTrue);
      expect(
        extracted.files.map((file) => file.sha256).toList(),
        manifest.files.map((file) => file.sha256).toList(),
      );
      expect(extracted.sections.map((section) => section.section), [
        BackupSection.sessions,
      ]);
      await worker.validate(stage, {BackupSection.sessions});
      await worker.publish(stage, {BackupSection.sessions});
      expect(
        await File('${docs.path}/chat-sessions-v1/${session.id}.json')
            .readAsBytes(),
        contents[sessionPath],
      );
      expect(await Directory('${docs.path}/compatibility').exists(), isFalse);
      expect(
        await Directory('${docs.path}/compatibility-v1').exists(),
        isFalse,
      );
      await worker.finalize();
      expect(await File('$stage/$retiredPath').readAsBytes(), retiredBytes);
    } finally {
      await worker?.close();
      await root.delete(recursive: true);
    }
  });

  test(
    'empty selected sections export, preview, validate, publish and roll back',
    () async {
      final root = await Directory.systemTemp.createTemp('nyx-backup-worker-');
      BackupWorkerClient? worker;
      try {
        final docs = await Directory('${root.path}/documents').create();
        final support = await Directory('${root.path}/support').create();
        final cache = await Directory('${root.path}/cache').create();
        final workspace = await Directory('${cache.path}/workspace').create();
        worker = await BackupWorkerClient.start(
          BackupPaths(
            documents: docs.path,
            support: support.path,
            cache: cache.path,
          ),
        );
        final skipped = await worker.export(
          workspace.path,
          {BackupSection.characters, BackupSection.sessions},
          null,
          DateTime.utc(2026),
        );
        expect(skipped.values, everyElement(0));
        final manifest = await worker.extract(
          '${workspace.path}/backup.zip',
          '${workspace.path}/stage',
        );
        expect(manifest.files, isEmpty);
        expect(manifest.sections.length, 2);
        await worker.validate('${workspace.path}/stage', {
          BackupSection.characters,
          BackupSection.sessions,
        });
        final old = File('${docs.path}/characters-v1/old-record/card.json');
        await old.parent.create(recursive: true);
        await old.writeAsString('old data');
        await worker.publish('${workspace.path}/stage', {
          BackupSection.characters,
          BackupSection.sessions,
        });
        expect(await old.exists(), isFalse);
        await worker.rollback();
        expect(await old.readAsString(), 'old data');
        await worker.publish('${workspace.path}/stage', {
          BackupSection.characters,
          BackupSection.sessions,
        });
        await worker.finalize();
        expect(await old.exists(), isFalse);
      } finally {
        await worker?.close();
        await root.delete(recursive: true);
      }
    },
  );
}
