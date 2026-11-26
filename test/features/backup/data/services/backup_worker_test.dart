// 验证后台消息协议、空分区索引与分区发布回滚在实际 isolate 中可组合使用。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/backup/data/services/backup_worker.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';

void main() {
  test('empty selected sections export, preview, validate, publish and roll back', () async {
    final root = await Directory.systemTemp.createTemp('nyx-backup-worker-');
    BackupWorkerClient? worker;
    try {
      final docs = await Directory('${root.path}/documents').create();
      final support = await Directory('${root.path}/support').create();
      final cache = await Directory('${root.path}/cache').create();
      final workspace = await Directory('${cache.path}/workspace').create();
      worker = await BackupWorkerClient.start(BackupPaths(documents: docs.path, support: support.path, cache: cache.path));
      final skipped = await worker.export(workspace.path, {BackupSection.characters, BackupSection.sessions}, null, DateTime.utc(2026));
      expect(skipped.values, everyElement(0));
      final manifest = await worker.extract('${workspace.path}/backup.zip', '${workspace.path}/stage');
      expect(manifest.files, isEmpty);
      expect(manifest.sections.length, 2);
      await worker.validate('${workspace.path}/stage', {BackupSection.characters, BackupSection.sessions});
      final old = File('${docs.path}/characters-v1/old-record/card.json');
      await old.parent.create(recursive: true);
      await old.writeAsString('old data');
      await worker.publish('${workspace.path}/stage', {BackupSection.characters, BackupSection.sessions});
      expect(await old.exists(), isFalse);
      await worker.rollback();
      expect(await old.readAsString(), 'old data');
      await worker.publish('${workspace.path}/stage', {BackupSection.characters, BackupSection.sessions});
      await worker.finalize();
      expect(await old.exists(), isFalse);
    } finally {
      await worker?.close();
      await root.delete(recursive: true);
    }
  });
}
