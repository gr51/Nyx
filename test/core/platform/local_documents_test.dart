// 验证文档选择的错误契约、参数预检和不可信长度下的字节上限。
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/generated/local_documents.g.dart' as pigeon;
import 'package:nyx/core/platform/local_documents.dart';

const _pickChannelName =
    'dev.flutter.pigeon.nyx.NyxLocalDocumentsHostApi.pickDocument';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final channel = BasicMessageChannel<Object?>(
    _pickChannelName,
    pigeon.NyxLocalDocumentsHostApi.pigeonChannelCodec,
    binaryMessenger: messenger,
  );
  final requests = <pigeon.LocalDocumentPickRequest>[];

  void mockPick(
    Future<pigeon.LocalDocumentTransferResult> Function(
      pigeon.LocalDocumentRequestScope scope,
      pigeon.LocalDocumentPickRequest request,
    )?
    handler,
  ) {
    messenger.setMockDecodedMessageHandler<Object?>(
      channel,
      handler == null
          ? null
          : (message) async {
              final arguments = message! as List<Object?>;
              final scope = arguments[0]! as pigeon.LocalDocumentRequestScope;
              final request = arguments[1]! as pigeon.LocalDocumentPickRequest;
              requests.add(request);
              final result = await handler(scope, request);
              return <Object?>[result];
            },
    );
  }

  pigeon.LocalDocumentTransferResult cancelled(
    pigeon.LocalDocumentRequestScope scope,
  ) => pigeon.LocalDocumentTransferResult(
    scope: scope,
    outcome: pigeon.LocalDocumentTransferOutcome.cancelled,
  );

  pigeon.LocalDocumentTransferResult completed(
    pigeon.LocalDocumentRequestScope scope, {
    String name = '文档.json',
    List<int> bytes = const [1, 2, 3, 4],
  }) => pigeon.LocalDocumentTransferResult(
    scope: scope,
    outcome: pigeon.LocalDocumentTransferOutcome.completed,
    file: pigeon.LocalDocumentPickedFile(
      name: name,
      bytes: Uint8List.fromList(bytes),
    ),
  );

  pigeon.LocalDocumentTransferResult failed(
    pigeon.LocalDocumentRequestScope scope,
    pigeon.LocalDocumentFailureCode code,
  ) => pigeon.LocalDocumentTransferResult(
    scope: scope,
    outcome: pigeon.LocalDocumentTransferOutcome.failed,
    failure: pigeon.LocalDocumentFailure(code: code, interrupted: false),
  );

  tearDown(() {
    requests.clear();
    mockPick(null);
  });

  Future<LocalFile?> pick() => pickLocalFile(extensions: ['json'], maxBytes: 4);

  test('null and explicit cancellation remain silent', () async {
    mockPick((scope, request) async => cancelled(scope));
    expect(await pick(), isNull);
    for (final code in ['cancelled', 'canceled']) {
      mockPick((_, _) async => throw PlatformException(code: code));
      expect(await pick(), isNull);
    }
  });

  test('errors are classified without provider details', () async {
    for (final (error, issue) in [
      (MissingPluginException(), LocalDocumentIssue.unavailable),
      (PlatformException(code: 'unavailable'), LocalDocumentIssue.unavailable),
      (
        PlatformException(code: 'channel-error'),
        LocalDocumentIssue.unavailable,
      ),
    ]) {
      mockPick((_, _) async => throw error);
      await expectLater(
        pick(),
        throwsA(
          isA<LocalDocumentException>().having((e) => e.issue, 'issue', issue),
        ),
      );
    }
    for (final (code, issue) in [
      (pigeon.LocalDocumentFailureCode.busy, LocalDocumentIssue.busy),
      (pigeon.LocalDocumentFailureCode.failed, LocalDocumentIssue.failed),
    ]) {
      mockPick((scope, request) async => failed(scope, code));
      await expectLater(
        pick(),
        throwsA(
          isA<LocalDocumentException>().having((e) => e.issue, 'issue', issue),
        ),
      );
    }
    mockPick(
      (scope, request) async =>
          failed(scope, pigeon.LocalDocumentFailureCode.tooLarge),
    );
    await expectLater(pick(), throwsA(isA<LocalDocumentTooLarge>()));
  });

  test('concurrent selection is busy and cancellation releases slot', () async {
    final pending = Completer<pigeon.LocalDocumentTransferResult>();
    late pigeon.LocalDocumentRequestScope pendingScope;
    mockPick((scope, request) {
      pendingScope = scope;
      return pending.future;
    });
    final first = pick();
    await expectLater(
      pick(),
      throwsA(
        isA<LocalDocumentException>().having(
          (e) => e.issue,
          'issue',
          LocalDocumentIssue.busy,
        ),
      ),
    );
    expect(requests, hasLength(1));
    pending.complete(cancelled(pendingScope));
    expect(await first, isNull);
    mockPick((scope, request) async => cancelled(scope));
    expect(await pick(), isNull);
    expect(requests, hasLength(2));
  });

  test('rejects invalid limits and extensions before picker', () async {
    mockPick((scope, request) async => completed(scope));
    for (final extensions in <List<String>>[
      [],
      ['unknown'],
      ['../json'],
    ]) {
      await expectLater(
        pickLocalFile(extensions: extensions, maxBytes: 4),
        throwsArgumentError,
      );
    }
    for (final limit in [0, -1]) {
      await expectLater(
        pickLocalFile(extensions: ['json'], maxBytes: limit),
        throwsArgumentError,
      );
    }
    expect(requests, isEmpty);
  });

  test(
    'oversized native file rejects before use and exact limit succeeds',
    () async {
      mockPick(
        (scope, request) async => completed(scope, bytes: [1, 2, 3, 4, 5]),
      );
      await expectLater(pick(), throwsA(isA<LocalDocumentTooLarge>()));
      mockPick((scope, request) async => completed(scope, bytes: [1, 2, 3, 4]));
      final file = await pick();
      expect(file?.name, '文档.json');
      expect(file?.bytes, [1, 2, 3, 4]);
    },
  );

  test('platform-reported completion cannot bypass the byte cap', () async {
    mockPick(
      (scope, request) async =>
          completed(scope, name: '报告.json', bytes: [1, 2, 3, 4, 5, 6]),
    );
    await expectLater(pick(), throwsA(isA<LocalDocumentTooLarge>()));
    expect(requests, hasLength(1));
  });

  test('provider filename cannot smuggle path or control characters', () async {
    for (final name in ['../x.json', 'x\u007f.json', 'x:stream.json']) {
      mockPick(
        (scope, request) async => completed(scope, name: name, bytes: [1]),
      );
      await expectLater(pick(), throwsA(isA<LocalDocumentException>()));
      expect(requests, hasLength(1));
      requests.clear();
    }
  });
}
