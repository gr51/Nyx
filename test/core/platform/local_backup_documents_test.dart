// 验证流式备份平台协议、取消与安全失败分类，不通过通道传输整包字节。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_backup_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.nyx/local_documents');
  const platform = LocalBackupDocuments();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'save sends a path and ZIP metadata, pick sends only a destination',
    () async {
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

  test('cancel and platform error codes retain their semantics', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => 'cancelled');
    expect(await platform.pick(destinationPath: '/cache/input.zip'), isFalse);
    expect(
      await platform.save(
        sourcePath: '/cache/source.zip',
        suggestedName: 'x.zip',
      ),
      LocalDocumentSaveResult.cancelled,
    );
    for (final entry in {
      'busy': BackupDocumentIssue.busy,
      'too_large': BackupDocumentIssue.tooLarge,
      'unavailable': BackupDocumentIssue.unavailable,
      'failed': BackupDocumentIssue.failed,
    }.entries) {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: entry.key);
      });
      await expectLater(
        platform.pick(destinationPath: '/cache/input.zip'),
        throwsA(
          isA<BackupDocumentException>().having(
            (e) => e.issue,
            'issue',
            entry.value,
          ),
        ),
      );
    }
  });

  test(
    'both operations classify missing plugin, invalid responses and errors',
    () async {
      final operations = <Future<Object?> Function()>[
        () => platform.pick(destinationPath: '/cache/input.zip'),
        () => platform.save(
          sourcePath: '/cache/source.zip',
          suggestedName: 'x.zip',
        ),
      ];
      for (final operation in operations) {
        messenger.setMockMethodCallHandler(channel, null);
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
        for (final response in <Object?>[
          null,
          true,
          'unexpected',
          {'path': 'private'},
        ]) {
          messenger.setMockMethodCallHandler(channel, (_) async => response);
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
          ('too_large', BackupDocumentIssue.tooLarge),
          ('busy', BackupDocumentIssue.busy),
          ('unavailable', BackupDocumentIssue.unavailable),
          ('unknown', BackupDocumentIssue.failed),
        ]) {
          messenger.setMockMethodCallHandler(channel, (_) async {
            throw PlatformException(
              code: code,
              message: 'private-path',
              details: 'private',
            );
          });
          await expectLater(
            operation(),
            throwsA(
              isA<BackupDocumentException>()
                  .having((e) => e.issue, 'issue', issue)
                  .having(
                    (e) => e.toString(),
                    'safe error',
                    isNot(contains('private')),
                  ),
            ),
          );
        }
      }
    },
  );

  test(
    'rejects unsafe paths and ZIP names before opening native picker',
    () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        calls++;
        return 'saved';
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
    'cancel exceptions release callers and subsequent calls may succeed',
    () async {
      for (final code in ['cancelled', 'canceled']) {
        messenger.setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(code: code);
        });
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
      messenger.setMockMethodCallHandler(channel, (_) async => 'picked');
      expect(await platform.pick(destinationPath: '/cache/input.zip'), isTrue);
    },
  );
}
