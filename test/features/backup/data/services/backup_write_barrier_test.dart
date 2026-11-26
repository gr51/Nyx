// 验证恢复屏障等待文档与模型的既有写入都结束，避免替换后旧队列再次落盘。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/features/backup/data/services/backup_write_barrier.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_write_queue.dart';

import '../../../../support/model_backup_fixture.dart';

void main() {
  test('drain waits for both document and secure configuration writes', () async {
    final root = await Directory.systemTemp.createTemp('nyx-backup-barrier-');
    final documentStarted = Completer<void>();
    final modelStarted = Completer<void>();
    final releaseDocument = Completer<void>();
    final releaseModel = Completer<void>();
    final store = BackupMemorySecureStore();
    final document = AtomicDocumentFile(
      fileName: 'fixture.json',
      maxBytes: 1024,
      documentsDirectory: () async => root,
    );
    final documentWrite = document.exclusive(() async {
      documentStarted.complete();
      await releaseDocument.future;
    });
    final modelWrite = ModelConfigurationWriteQueue.run(store, () async {
      modelStarted.complete();
      await releaseModel.future;
    });
    Future<void>? barrier;
    try {
      await Future.wait([documentStarted.future, modelStarted.future]);
      var drained = false;
      barrier = BackupWriteBarrier.drain(secureStore: store).then((_) {
        drained = true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(drained, isFalse);
      releaseDocument.complete();
      await documentWrite;
      await Future<void>.delayed(Duration.zero);
      expect(drained, isFalse);
      releaseModel.complete();
      await modelWrite;
      await barrier;
      expect(drained, isTrue);
    } finally {
      if (!releaseDocument.isCompleted) {
        releaseDocument.complete();
      }
      if (!releaseModel.isCompleted) {
        releaseModel.complete();
      }
      await Future.wait([documentWrite, modelWrite]);
      await barrier;
      await root.delete(recursive: true);
    }
  });
}
