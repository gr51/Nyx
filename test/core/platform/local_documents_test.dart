// 验证文档选择的错误契约、参数预检和不可信长度下的流式字节上限。
import 'dart:async';
import 'dart:typed_data';

// 平台替身使用既有 file_selector 的接口依赖，不新增运行时依赖。
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart'
    show PlatformException, MissingPluginException;
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_documents.dart';

class _Picker extends FileSelectorPlatform {
  XFile? file;
  Exception? error;
  Completer<XFile?>? pending;
  int calls = 0;
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    calls++;
    if (error case final failure?) throw failure;
    if (pending case final waiting?) return waiting.future;
    return file;
  }
}

class _StreamFile extends XFile {
  _StreamFile(this.reportedLength, this.chunks, {this.filename = '文档.json'})
    : super('unused');
  final int reportedLength;
  final List<List<int>> chunks;
  final String filename;
  bool opened = false;
  bool closed = false;
  @override
  String get name => filename;
  @override
  Future<int> length() async => reportedLength;
  @override
  Stream<Uint8List> openRead([int? start, int? end]) async* {
    opened = true;
    try {
      for (final chunk in chunks) {
        yield Uint8List.fromList(chunk);
      }
    } finally {
      closed = true;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FileSelectorPlatform original;
  late _Picker picker;
  setUp(() {
    original = FileSelectorPlatform.instance;
    picker = _Picker();
    FileSelectorPlatform.instance = picker;
  });
  tearDown(() {
    FileSelectorPlatform.instance = original;
  });
  Future<LocalFile?> pick() => pickLocalFile(extensions: ['json'], maxBytes: 4);

  test('null and explicit cancellation remain silent', () async {
    expect(await pick(), isNull);
    for (final code in ['cancelled', 'canceled']) {
      picker.error = PlatformException(code: code);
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
      (PlatformException(code: 'busy'), LocalDocumentIssue.busy),
      (
        PlatformException(code: 'unknown', message: 'private-path'),
        LocalDocumentIssue.failed,
      ),
    ]) {
      picker.error = error;
      await expectLater(
        pick(),
        throwsA(
          isA<LocalDocumentException>().having((e) => e.issue, 'issue', issue),
        ),
      );
    }
    picker.error = PlatformException(code: 'too_large');
    await expectLater(pick(), throwsA(isA<LocalDocumentTooLarge>()));
  });
  test('concurrent selection is busy and cancellation releases slot', () async {
    final pending = Completer<XFile?>();
    picker.pending = pending;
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
    expect(picker.calls, 1);
    pending.complete(null);
    expect(await first, isNull);
    picker.pending = null;
    expect(await pick(), isNull);
    expect(picker.calls, 2);
  });
  test('rejects invalid limits and extensions before picker', () async {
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
    expect(picker.calls, 0);
  });
  test(
    'oversized metadata rejects before stream and exact limit succeeds',
    () async {
      final large = _StreamFile(5, []);
      picker.file = large;
      await expectLater(pick(), throwsA(isA<LocalDocumentTooLarge>()));
      expect(large.opened, isFalse);
      picker.file = _StreamFile(4, [
        [1, 2],
        [3, 4],
      ]);
      final file = await pick();
      expect(file?.name, '文档.json');
      expect(file?.bytes, [1, 2, 3, 4]);
    },
  );
  test(
    'underreported size cannot bypass stream cap and closes stream',
    () async {
      final file = _StreamFile(1, [
        [1, 2],
        [3, 4, 5],
        [6],
      ]);
      picker.file = file;
      await expectLater(pick(), throwsA(isA<LocalDocumentTooLarge>()));
      expect(file.closed, isTrue);
    },
  );
  test('provider filename cannot smuggle path or control characters', () async {
    for (final name in ['../x.json', 'x\u007f.json', 'x:stream.json']) {
      final file = _StreamFile(1, [
        [1],
      ], filename: name);
      picker.file = file;
      await expectLater(pick(), throwsA(isA<LocalDocumentException>()));
      expect(file.opened, isFalse);
    }
  });
}
