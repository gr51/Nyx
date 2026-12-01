// 验证流式备份平台协议、取消与安全失败分类，不通过通道传输整包字节。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/generated/local_documents.g.dart' as pigeon;
import 'package:nyx/core/platform/local_backup_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const platform = LocalBackupDocuments();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final exportChannel = BasicMessageChannel<Object?>(
    'dev.flutter.pigeon.nyx.NyxLocalDocumentsHostApi.exportPrivateDocument',
    pigeon.NyxLocalDocumentsHostApi.pigeonChannelCodec,
    binaryMessenger: messenger,
  );
  final importChannel = BasicMessageChannel<Object?>(
    'dev.flutter.pigeon.nyx.NyxLocalDocumentsHostApi.importBackup',
    pigeon.NyxLocalDocumentsHostApi.pigeonChannelCodec,
    binaryMessenger: messenger,
  );

  Future<void> mockExport(
    Future<Object?> Function(Object? message)? handler,
  ) async {
    messenger.setMockDecodedMessageHandler<Object?>(exportChannel, handler);
  }

  Future<void> mockImport(
    Future<Object?> Function(Object? message)? handler,
  ) async {
    messenger.setMockDecodedMessageHandler<Object?>(importChannel, handler);
  }

  Future<void> mockBoth(
    Future<Object?> Function(Object? message)? handler,
  ) async {
    await mockExport(handler);
    await mockImport(handler);
  }

  Object reply(
    Object? message, {
    pigeon.LocalDocumentTransferOutcome outcome =
        pigeon.LocalDocumentTransferOutcome.completed,
    pigeon.LocalDocumentFailure? failure,
  }) {
    final scope =
        (message! as List<Object?>)[0]! as pigeon.LocalDocumentRequestScope;
    return <Object?>[
      pigeon.LocalDocumentTransferResult(
        scope: scope,
        outcome: outcome,
        failure: failure,
      ),
    ];
  }

  tearDown(() async {
    await mockBoth(null);
  });

  test(
    'save sends a path and ZIP metadata, pick sends only a destination',
    () async {
      await mockExport((message) async {
        final arguments = message! as List<Object?>;
        final request =
            arguments[1]! as pigeon.LocalDocumentPrivateExportRequest;
        expect(request.sourcePath, '/cache/source.zip');
        expect(request.mimeType, 'application/zip');
        expect(request.suggestedName, 'nyx-backup.zip');
        return reply(message);
      });
      await mockImport((message) async {
        final arguments = message! as List<Object?>;
        final request =
            arguments[1]! as pigeon.LocalDocumentBackupImportRequest;
        expect(request.destinationPath, '/cache/input.zip');
        return reply(message);
      });
      expect(
        await platform.save(
          sourcePath: '/cache/source.zip',
          suggestedName: 'nyx-backup.zip',
        ),
        LocalDocumentSaveResult.saved,
      );
      expect(await platform.pick(destinationPath: '/cache/input.zip'), isTrue);
    },
  );

  test('cancel and typed failure codes retain their semantics', () async {
    await mockBoth(
      (message) async => reply(
        message,
        outcome: pigeon.LocalDocumentTransferOutcome.cancelled,
      ),
    );
    expect(await platform.pick(destinationPath: '/cache/input.zip'), isFalse);
    expect(
      await platform.save(
        sourcePath: '/cache/source.zip',
        suggestedName: 'x.zip',
      ),
      LocalDocumentSaveResult.cancelled,
    );
    for (final (code, issue) in [
      (pigeon.LocalDocumentFailureCode.busy, BackupDocumentIssue.busy),
      (pigeon.LocalDocumentFailureCode.tooLarge, BackupDocumentIssue.tooLarge),
      (
        pigeon.LocalDocumentFailureCode.unavailable,
        BackupDocumentIssue.unavailable,
      ),
      (pigeon.LocalDocumentFailureCode.failed, BackupDocumentIssue.failed),
    ]) {
      await mockImport(
        (message) async => reply(
          message,
          outcome: pigeon.LocalDocumentTransferOutcome.failed,
          failure: pigeon.LocalDocumentFailure(code: code, interrupted: false),
        ),
      );
      await expectLater(
        platform.pick(destinationPath: '/cache/input.zip'),
        throwsA(
          isA<BackupDocumentException>().having((e) => e.issue, 'issue', issue),
        ),
      );
    }
  });

  test(
    'both operations classify missing host APIs and invalid replies',
    () async {
      final operations = <Future<Object?> Function()>[
        () => platform.pick(destinationPath: '/cache/input.zip'),
        () => platform.save(
          sourcePath: '/cache/source.zip',
          suggestedName: 'x.zip',
        ),
      ];
      for (final (index, operation) in operations.indexed) {
        await mockBoth(null);
        await expectLater(
          operation(),
          throwsA(
            isA<BackupDocumentException>().having(
              (e) => e.issue,
              'issue',
              BackupDocumentIssue.unavailable,
            ),
          ),
        );
        for (final invalidReply in <Object?>[
          null,
          true,
          'unexpected',
          {'path': 'private'},
        ]) {
          if (index == 0) {
            await mockImport((_) async => <Object?>[invalidReply]);
          } else {
            await mockExport((_) async => <Object?>[invalidReply]);
          }
          await expectLater(
            operation(),
            throwsA(
              isA<BackupDocumentException>().having(
                (e) => e.issue,
                'issue',
                BackupDocumentIssue.failed,
              ),
            ),
          );
        }
        for (final (code, issue) in [
          (
            pigeon.LocalDocumentFailureCode.tooLarge,
            BackupDocumentIssue.tooLarge,
          ),
          (pigeon.LocalDocumentFailureCode.busy, BackupDocumentIssue.busy),
          (
            pigeon.LocalDocumentFailureCode.unavailable,
            BackupDocumentIssue.unavailable,
          ),
          (pigeon.LocalDocumentFailureCode.failed, BackupDocumentIssue.failed),
        ]) {
          Future<Object?> handler(Object? message) async => reply(
            message,
            outcome: pigeon.LocalDocumentTransferOutcome.failed,
            failure: pigeon.LocalDocumentFailure(
              code: code,
              interrupted: false,
            ),
          );
          if (index == 0) {
            await mockImport(handler);
          } else {
            await mockExport(handler);
          }
          await expectLater(
            operation(),
            throwsA(
              isA<BackupDocumentException>().having(
                (e) => e.issue,
                'issue',
                issue,
              ),
            ),
          );
        }
      }
    },
  );

  test(
    'rejects unsafe paths and ZIP names before invoking host APIs',
    () async {
      var calls = 0;
      await mockBoth((message) async {
        calls++;
        return reply(message);
      });
      for (final path in [
        '',
        'relative.zip',
        '/cache/../x.zip',
        '/cache/./x.zip',
        '/cache//x.zip',
        '/cache/',
        '/cache/x\u0000.zip',
        '/cache/x\u007f.zip',
        '/cache/x:stream.zip',
        '/cache/x\\y.zip',
        '/${'x' * 4096}',
      ]) {
        await expectLater(
          platform.pick(destinationPath: path),
          throwsA(isA<BackupDocumentException>()),
        );
        await expectLater(
          platform.save(sourcePath: path, suggestedName: 'x.zip'),
          throwsA(isA<BackupDocumentException>()),
        );
      }
      for (final name in [
        '',
        '../x.zip',
        'x.json',
        ' x.zip',
        'x\u0085.zip',
        'x?.zip',
        '${'a' * 237}.zip',
      ]) {
        await expectLater(
          platform.save(sourcePath: '/cache/source.zip', suggestedName: name),
          throwsA(isA<BackupDocumentException>()),
        );
      }
      expect(calls, 0);
    },
  );

  test(
    'cancel outcomes release callers and subsequent calls may succeed',
    () async {
      await mockBoth(
        (message) async => reply(
          message,
          outcome: pigeon.LocalDocumentTransferOutcome.cancelled,
        ),
      );
      expect(await platform.pick(destinationPath: '/cache/input.zip'), isFalse);
      expect(
        await platform.save(
          sourcePath: '/cache/source.zip',
          suggestedName: 'x.zip',
        ),
        LocalDocumentSaveResult.cancelled,
      );
      for (final code in ['cancelled', 'canceled']) {
        await mockBoth((_) async => <Object?>[code, null, null]);
        expect(
          await platform.pick(destinationPath: '/cache/input.zip'),
          isFalse,
        );
        expect(
          await platform.save(
            sourcePath: '/cache/source.zip',
            suggestedName: 'x.zip',
          ),
          LocalDocumentSaveResult.cancelled,
        );
      }
      await mockImport((message) async => reply(message));
      expect(await platform.pick(destinationPath: '/cache/input.zip'), isTrue);
    },
  );
}
