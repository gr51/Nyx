// 用真实临时目录验证单文档的有界读取、整份替换、冲突拒绝与排队执行。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';

Uint8List _bytes(String text) => Uint8List.fromList(text.codeUnits);

void main() {
  late Directory directory;
  AtomicDocumentFile open({int maxBytes = 64}) => AtomicDocumentFile(
    fileName: 'document.json',
    maxBytes: maxBytes,
    documentsDirectory: () async => directory,
  );
  File stored() => File('${directory.path}/document.json');
  List<String> names() => [
    for (final entry in directory.listSync())
      entry.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty),
  ];

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-document-');
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('a document that was never written reads as absent', () async {
    expect(await open().read(), isNull);
  });

  test('replace publishes the new bytes and leaves nothing staged', () async {
    final file = open();
    await file.replace(expected: null, next: _bytes('one'));
    expect(await file.read(), _bytes('one'));

    await file.replace(expected: _bytes('one'), next: _bytes('two'));
    expect(await file.read(), _bytes('two'));
    expect(names(), ['document.json']);
  });

  test('replace refuses when the document is not the expected one', () async {
    final file = open();
    await file.replace(expected: null, next: _bytes('one'));

    for (final expected in [null, _bytes('two'), _bytes('on')]) {
      await expectLater(
        file.replace(expected: expected, next: _bytes('three')),
        throwsA(isA<DocumentConflictException>()),
      );
    }
    expect(await file.read(), _bytes('one'));
    expect(names(), ['document.json']);
  });

  test('a document over the limit is neither read nor written', () async {
    final file = open(maxBytes: 4);
    await expectLater(
      file.replace(expected: null, next: _bytes('12345')),
      throwsA(isA<DocumentTooLargeException>()),
    );
    expect(names(), isEmpty);

    await file.replace(expected: null, next: _bytes('1234'));
    expect(await file.read(), _bytes('1234'));
    await stored().writeAsBytes(_bytes('12345'));
    await expectLater(file.read(), throwsA(isA<DocumentTooLargeException>()));
  });

  test('a directory in the document path is refused, not replaced', () async {
    await Directory(stored().path).create();
    final file = open();

    await expectLater(file.read(), throwsA(isA<FileSystemException>()));
    await expectLater(
      file.replace(expected: null, next: _bytes('one')),
      throwsA(isA<FileSystemException>()),
    );
    expect(names(), ['document.json']);
    expect(FileSystemEntity.isDirectorySync(stored().path), isTrue);
  });

  test('a missing documents directory fails instead of reading as absent', () {
    final file = AtomicDocumentFile(
      fileName: 'document.json',
      maxBytes: 64,
      documentsDirectory: () async => Directory('${directory.path}/missing'),
    );

    expect(file.read(), throwsA(isA<FileSystemException>()));
  });

  test('exclusive runs read-modify-replace sequences one at a time', () async {
    final file = open();
    await file.replace(expected: null, next: _bytes('0'));

    Future<void> increment(AtomicDocumentFile handle) =>
        handle.exclusive(() async {
          final before = (await handle.read())!;
          // Yield, so an unqueued sequence would read the same starting value.
          await Future<void>.delayed(Duration.zero);
          final next = int.parse(String.fromCharCodes(before)) + 1;
          await handle.replace(expected: before, next: _bytes('$next'));
        });
    // A second handle on the same path shares the queue.
    await Future.wait([
      for (var index = 0; index < 8; index++)
        increment(index.isEven ? file : open()),
    ]);

    expect(String.fromCharCodes((await file.read())!), '8');
  });

  test('a failed exclusive action does not block the next one', () async {
    final file = open();
    await expectLater(
      file.exclusive<void>(() async => throw StateError('failed')),
      throwsStateError,
    );

    expect(await file.exclusive(() async => 'ran'), 'ran');
  });
}
