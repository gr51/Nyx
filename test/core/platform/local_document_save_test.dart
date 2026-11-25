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

  for (final unexpected in <Object?>[null, true, false, 'other']) {
    test('unexpected $unexpected result is failure, not cancellation', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => unexpected);
      await expectLater(
        save(),
        throwsA(isA<LocalDocumentSaveException>().having(
          (error) => error.issue,
          'issue',
          LocalDocumentSaveIssue.failed,
        )),
      );
    });
  }

  for (final (name, mime) in [
    ('character.json', 'application/json'),
    ('conversation.jsonl', 'application/json'),
    ('conversation.txt', 'text/plain'),
    ('conversation.md', 'text/markdown'),
  ]) {
    test('saves $name through the same typed contract', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'saveDocument');
        expect((call.arguments as Map)['mimeType'], mime);
        return 'saved';
      });
      expect(
        await saveLocalDocument(
          suggestedName: name,
          mimeType: mime,
          bytes: Uint8List.fromList([65]),
        ),
        LocalDocumentSaveResult.saved,
      );
    });
  }

  for (final (name, mime, size) in [
    ('../card.json', 'application/json', 1),
    ('folder\\\\card.json', 'application/json', 1),
    ('bad\ncard.json', 'application/json', 1),
    ('card.json', 'text/plain', 1),
    ('card.txt', 'text/markdown', 1),
    ('card.html', 'text/html', 1),
    ('card.json', 'application/json', 0),
    ('card.json', 'application/json', 8 * 1024 * 1024 + 1),
  ]) {
    test('rejects invalid document before opening a picker: $name/$mime/$size', () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        calls++;
        return 'saved';
      });
      await expectLater(
        saveLocalDocument(
          suggestedName: name,
          mimeType: mime,
          bytes: Uint8List(size),
        ),
        throwsA(isA<LocalDocumentSaveException>().having(
          (error) => error.issue,
          'issue',
          LocalDocumentSaveIssue.failed,
        )),
      );
      expect(calls, 0);
    });
  }
}
