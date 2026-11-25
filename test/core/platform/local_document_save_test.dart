// 验证平台保存边界只传递内容与建议名称，并将取消和错误转换为类型化结果。

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_document_save.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.nyx/local_documents');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<LocalDocumentSaveResult> save() => saveLocalDocument(
    suggestedName: '角色.json',
    mimeType: 'application/json',
    bytes: Uint8List.fromList([123, 125]),
  );

  for (final (native, expected) in [
    ('saved', LocalDocumentSaveResult.saved),
    ('cancelled', LocalDocumentSaveResult.cancelled),
  ]) {
    test(
      'maps native $native response without exposing a destination',
      () async {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'saveDocument');
          expect(call.arguments, {
            'suggestedName': '角色.json',
            'mimeType': 'application/json',
            'bytes': Uint8List.fromList([123, 125]),
          });
          return native;
        });
        expect(await save(), expected);
      },
    );
  }

  for (final (native, expected) in [
    ('busy', LocalDocumentSaveIssue.busy),
    ('unavailable', LocalDocumentSaveIssue.unavailable),
    ('failed', LocalDocumentSaveIssue.failed),
    ('unknown', LocalDocumentSaveIssue.failed),
  ]) {
    test('maps native $native error without passing private details', () async {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(
          code: native,
          message: '/data/private/document.json',
          details: 'private details',
        );
      });
      await expectLater(
        save(),
        throwsA(
          isA<LocalDocumentSaveException>().having(
            (error) => error.issue,
            'issue',
            expected,
          ),
        ),
      );
    });
  }

  test('missing plugin is unavailable, not cancellation', () async {
    await expectLater(
      save(),
      throwsA(
        isA<LocalDocumentSaveException>().having(
          (error) => error.issue,
          'issue',
          LocalDocumentSaveIssue.unavailable,
        ),
      ),
    );
  });

  test('unexpected null result is failure, not cancellation', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    await expectLater(
      save(),
      throwsA(
        isA<LocalDocumentSaveException>().having(
          (error) => error.issue,
          'issue',
          LocalDocumentSaveIssue.failed,
        ),
      ),
    );
  });
}
