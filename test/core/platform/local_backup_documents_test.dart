// 验证流式备份平台协议、取消与安全失败分类，不通过通道传输整包字节。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_backup_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.nyx/local_documents');
  const platform = LocalBackupDocuments();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() { messenger.setMockMethodCallHandler(channel, null); });

  test('save sends a path and ZIP metadata, pick sends only a destination', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      final arguments = call.arguments as Map;
      expect(arguments.containsKey('bytes'), isFalse);
      if (call.method == 'savePrivateFile') {
        expect(arguments['mimeType'], 'application/zip');
        expect(arguments['sourcePath'], '/cache/source.zip');
        return 'saved';
      }
      expect(call.method, 'pickBackupFile');
      expect(arguments['destinationPath'], '/cache/input.zip');
      return 'picked';
    });
    expect(await platform.save(sourcePath: '/cache/source.zip', suggestedName: 'nyx-backup.zip'), LocalDocumentSaveResult.saved);
    expect(await platform.pick(destinationPath: '/cache/input.zip'), isTrue);
  });

  test('cancel and platform error codes retain their semantics', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => 'cancelled');
    expect(await platform.pick(destinationPath: '/cache/input.zip'), isFalse);
    expect(await platform.save(sourcePath: '/cache/source.zip', suggestedName: 'x.zip'), LocalDocumentSaveResult.cancelled);
    for (final entry in {'busy': BackupDocumentIssue.busy, 'too_large': BackupDocumentIssue.tooLarge,
      'unavailable': BackupDocumentIssue.unavailable, 'failed': BackupDocumentIssue.failed}.entries) {
      messenger.setMockMethodCallHandler(channel, (_) async { throw PlatformException(code: entry.key); });
      await expectLater(platform.pick(destinationPath: '/cache/input.zip'),
        throwsA(isA<BackupDocumentException>().having((e) => e.issue, 'issue', entry.value)));
    }
  });
}
