// 验证平台保存边界只传递内容与建议名称，并将取消和错误转换为类型化结果。

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/generated/local_documents.g.dart' as pigeon;
import 'package:nyx/core/platform/local_document_save.dart';

const _channelName =
    'dev.flutter.pigeon.nyx.NyxLocalDocumentsHostApi.exportDocument';
final _binaryMessenger =
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
final _channel = BasicMessageChannel<Object?>(
  _channelName,
  pigeon.NyxLocalDocumentsHostApi.pigeonChannelCodec,
  binaryMessenger: _binaryMessenger,
);

Future<void> _mockExport(
  Future<Object?> Function(Object? message)? handler,
) async {
  _binaryMessenger.setMockDecodedMessageHandler<Object?>(_channel, handler);
}

Object _transferReply(
  pigeon.LocalDocumentRequestScope scope, {
  pigeon.LocalDocumentTransferOutcome outcome =
      pigeon.LocalDocumentTransferOutcome.completed,
  pigeon.LocalDocumentFailure? failure,
}) => <Object?>[
  pigeon.LocalDocumentTransferResult(
    scope: scope,
    outcome: outcome,
    failure: failure,
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => _mockExport(null));

  Future<LocalDocumentSaveResult> save() => saveLocalDocument(
    suggestedName: '角色.json',
    mimeType: 'application/json',
    bytes: Uint8List.fromList([123, 125]),
  );

  for (final (native, expected) in [
    (
      pigeon.LocalDocumentTransferOutcome.completed,
      LocalDocumentSaveResult.saved,
    ),
    (
      pigeon.LocalDocumentTransferOutcome.cancelled,
      LocalDocumentSaveResult.cancelled,
    ),
  ]) {
    test(
      'maps native $native response without exposing a destination',
      () async {
        await _mockExport((message) async {
          final arguments = message! as List<Object?>;
          final scope = arguments[0]! as pigeon.LocalDocumentRequestScope;
          final request = arguments[1]! as pigeon.LocalDocumentSaveRequest;
          expect(request.suggestedName, '角色.json');
          expect(request.mimeType, 'application/json');
          expect(request.bytes, Uint8List.fromList([123, 125]));
          return _transferReply(scope, outcome: native);
        });
        expect(await save(), expected);
      },
    );
  }

  for (final (native, expected) in [
    (pigeon.LocalDocumentFailureCode.busy, LocalDocumentSaveIssue.busy),
    (
      pigeon.LocalDocumentFailureCode.unavailable,
      LocalDocumentSaveIssue.unavailable,
    ),
    (pigeon.LocalDocumentFailureCode.failed, LocalDocumentSaveIssue.failed),
    (pigeon.LocalDocumentFailureCode.tooLarge, LocalDocumentSaveIssue.failed),
  ]) {
    test('maps native $native error without passing private details', () async {
      await _mockExport((message) async {
        final scope =
            (message! as List<Object?>)[0]! as pigeon.LocalDocumentRequestScope;
        return _transferReply(
          scope,
          outcome: pigeon.LocalDocumentTransferOutcome.failed,
          failure: pigeon.LocalDocumentFailure(
            code: native,
            interrupted: false,
          ),
        );
      });
      await expectLater(
        save(),
        throwsA(
          isA<LocalDocumentSaveException>()
              .having((error) => error.issue, 'issue', expected)
              .having(
                (error) => error.toString(),
                'safe error',
                isNot(contains('private')),
              ),
        ),
      );
    });
  }

  test('missing host API is unavailable, not cancellation', () async {
    await _mockExport(null);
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

  for (final invalidReply in <Object?>[null, true, false, 'other']) {
    test(
      'unexpected $invalidReply result is failure, not cancellation',
      () async {
        await _mockExport((_) async => <Object?>[invalidReply]);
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
      },
    );
  }

  for (final (name, mime) in [
    ('character.json', 'application/json'),
    ('conversation.jsonl', 'application/json'),
    ('conversation.txt', 'text/plain'),
    ('conversation.md', 'text/markdown'),
    ('character.png', 'image/png'),
    ('character.charx', 'application/octet-stream'),
  ]) {
    test('saves $name through the same typed contract', () async {
      await _mockExport((message) async {
        final arguments = message! as List<Object?>;
        final scope = arguments[0]! as pigeon.LocalDocumentRequestScope;
        expect(
          (arguments[1]! as pigeon.LocalDocumentSaveRequest).mimeType,
          mime,
        );
        return _transferReply(scope);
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
    ('card\u007f.json', 'application/json', 1),
    ('card\u0085.json', 'application/json', 1),
    ('card:stream.json', 'application/json', 1),
    ('card?.json', 'application/json', 1),
    ('card*.json', 'application/json', 1),
    ('card|.json', 'application/json', 1),
    ('card<.json', 'application/json', 1),
    ('card>.json', 'application/json', 1),
    ('card".json', 'application/json', 1),
    (' card.json', 'application/json', 1),
    ('${'a' * 236}.json', 'application/json', 1),
    ('card.json', 'text/plain', 1),
    ('card.txt', 'text/markdown', 1),
    ('card.html', 'text/html', 1),
    ('card.json', 'application/json', 0),
    ('card.json', 'application/json', 8 * 1024 * 1024 + 1),
  ]) {
    test(
      'rejects invalid document before opening a picker: $name/$mime/$size',
      () async {
        var calls = 0;
        await _mockExport((_) async {
          calls++;
          return null;
        });
        await expectLater(
          saveLocalDocument(
            suggestedName: name,
            mimeType: mime,
            bytes: Uint8List(size),
          ),
          throwsA(
            isA<LocalDocumentSaveException>().having(
              (error) => error.issue,
              'issue',
              LocalDocumentSaveIssue.failed,
            ),
          ),
        );
        expect(calls, 0);
      },
    );
  }

  test(
    'exact byte and name limits accepted; explicit cancel errors are silent',
    () async {
      await _mockExport((message) async {
        final scope =
            (message! as List<Object?>)[0]! as pigeon.LocalDocumentRequestScope;
        return _transferReply(scope);
      });
      expect(
        await saveLocalDocument(
          suggestedName: '${'a' * 235}.json',
          mimeType: 'application/json',
          bytes: Uint8List(maxLocalDocumentSaveBytes),
        ),
        LocalDocumentSaveResult.saved,
      );
      await _mockExport((message) async {
        final scope =
            (message! as List<Object?>)[0]! as pigeon.LocalDocumentRequestScope;
        return _transferReply(
          scope,
          outcome: pigeon.LocalDocumentTransferOutcome.cancelled,
        );
      });
      expect(await save(), LocalDocumentSaveResult.cancelled);
      for (final code in ['cancelled', 'canceled']) {
        await _mockExport((_) async => <Object?>[code, null, null]);
        expect(await save(), LocalDocumentSaveResult.cancelled);
      }
    },
  );
}
