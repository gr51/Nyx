// 覆盖全局变量文件重启回放、CAS、幂等、压缩和发布中断的合成故障场景。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/repositories/local_global_variable_repository.dart';
import 'package:nyx/features/stories/data/services/global_variable_document.dart';
import 'package:nyx/features/stories/data/services/global_variable_mapper.dart';
import 'package:nyx/features/stories/data/services/variable_file_store.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_document_owner.dart';
import 'package:nyx/features/stories/domain/variables/variable_store.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';

VariableWriteOperation _operation(int expectedRevision, Object? value) => VariableWriteOperation.issue(
  expectedRevision: expectedRevision,
  address: VariableAddress.global(), values: VariableValues({'value': value}),
);

Matcher _failure(ChatSessionFailureKind kind) => throwsA(
  isA<ChatSessionFailure>().having((error) => error.kind, 'kind', kind),
);

void main() {
  late Directory directory;
  late _FaultStore files;
  late LocalGlobalVariableRepository repository;
  File mainFile() => File.fromUri(directory.uri.resolve(VariableFileStore.fileName));
  LocalGlobalVariableRepository reopen() => LocalGlobalVariableRepository(
    fileStore: VariableFileStore(documentsDirectory: () async => directory),
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-variable-synthetic-');
    files = _FaultStore(documentsDirectory: () async => directory);
    repository = LocalGlobalVariableRepository(fileStore: files);
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('reopens journal, deduplicates canonical values and rejects conflicting opId', () async {
    final first = VariableWriteOperation.issue(expectedRevision: 0,
        address: VariableAddress.global(), values: VariableValues({'a': 1, 'b': 2}));
    expect(await repository.write(expectedRevision: 0, operation: first), 1);
    final restarted = reopen();
    expect((await restarted.load()).values[VariableAddress.global()]!.entries, {'a': 1, 'b': 2});
    final reordered = VariableWriteOperation(opId: first.opId,
        address: VariableAddress.global(), values: VariableValues({'b': 2, 'a': 1}));
    expect(await restarted.write(expectedRevision: 0, operation: reordered), 1);
    expect(await restarted.write(expectedRevision: 1, operation: reordered), isNull);
    expect(await restarted.write(expectedRevision: 0,
        operation: VariableWriteOperation(opId: first.opId,
          address: first.address, values: VariableValues({'value': 'different'}))), isNull);
    expect((await restarted.load()).revision, 1);
  });

  test('two repository instances serialize CAS and only one commits', () async {
    final outcomes = await Future.wait([
      repository.write(expectedRevision: 0, operation: _operation(0, 1)),
      reopen().write(expectedRevision: 0, operation: _operation(0, 2)),
    ]);
    expect(outcomes.whereType<int>(), [1]);
    expect(outcomes.where((result) => result == null), hasLength(1));
    expect((await reopen().load()).revision, 1);
  });

  test('ack waits for rename and stale lease at publication rejects staged write', () async {
    files.pause = true;
    final lease = VariableWriteLease();
    var acknowledged = false;
    final writing = repository.writeLeased(expectedRevision: 0,
        operation: _operation(0, 1), lease: lease).then((result) {
      acknowledged = true;
      return result;
    });
    await files.reached.future;
    expect(acknowledged, isFalse);
    expect(await mainFile().exists(), isFalse);
    lease.revoke();
    files.release.complete();
    expect(await writing, isNull);
    expect((await reopen().load()).revision, 0);
  });

  test('failure before rename retains committed data and one ignored pending file', () async {
    await repository.write(expectedRevision: 0, operation: _operation(0, 1));
    final original = await mainFile().readAsBytes();
    files.failBefore = true;
    for (var index = 0; index < 3; index++) {
      await expectLater(repository.write(expectedRevision: 1,
          operation: _operation(1, index)), _failure(ChatSessionFailureKind.save));
    }
    expect(await mainFile().readAsBytes(), original);
    expect(await directory.list().length, 2);
    expect((await reopen().load()).revision, 1);
  });

  test('publication followed by lost ack is durable and retry does not reapply', () async {
    files.failAfter = true;
    final operation = _operation(0, 7);
    await expectLater(repository.write(expectedRevision: 0, operation: operation),
        _failure(ChatSessionFailureKind.save));
    final restarted = reopen();
    expect((await restarted.load()).revision, 1);
    expect(await restarted.write(expectedRevision: 0, operation: operation), 1);
    expect((await restarted.load()).revision, 1);
  });

  test('lost ack survives revoked activation, compaction and restart', () async {
    final operation = _operation(0, 'durable');
    final lease = VariableWriteLease();
    files.failAfter = true;
    await expectLater(repository.writeLeased(expectedRevision: 0,
        operation: operation, lease: lease), _failure(ChatSessionFailureKind.save));
    lease.revoke();
    expect(await repository.writeLeased(expectedRevision: 0,
        operation: operation, lease: lease), isNull);
    await reopen().compact();
    final before = await mainFile().readAsBytes();
    expect(await reopen().writeLeased(expectedRevision: 0,
        operation: operation, lease: VariableWriteLease()), 1);
    expect(await mainFile().readAsBytes(), before);
    final changed = VariableWriteOperation(opId: operation.opId,
        address: operation.address, values: VariableValues({'value': 'changed'}));
    expect(await reopen().write(expectedRevision: 0, operation: changed), isNull);
    expect(await reopen().write(expectedRevision: 1, operation: operation), isNull);
    expect((await reopen().load()).revision, 1);
  });

  test('interrupted staging leaves prior commit readable and staging reusable', () async {
    await repository.write(expectedRevision: 0, operation: _operation(0, 1));
    final original = await mainFile().readAsBytes();
    files.failStage = true;
    await expectLater(repository.write(expectedRevision: 1, operation: _operation(1, 2)),
        _failure(ChatSessionFailureKind.save));
    expect(await mainFile().readAsBytes(), original);
    expect((await reopen().load()).revision, 1);
    files.failStage = false;
    expect(await repository.write(expectedRevision: 1, operation: _operation(1, 3)), 2);
    expect((await reopen().load()).values[VariableAddress.global()]!.entries, {'value': 3});
  });

  test('failed compaction cannot remove the acknowledged journal', () async {
    final operation = _operation(0, 1);
    await repository.write(expectedRevision: 0, operation: operation);
    files.failBefore = true;
    await expectLater(repository.compact(), _failure(ChatSessionFailureKind.save));
    final document = GlobalVariableMapper.decode(await mainFile().readAsBytes());
    expect(document.journal, hasLength(1));
    expect((await reopen().load()).revision, 1);
    expect(await reopen().write(expectedRevision: 0, operation: operation), 1);
  });

  test('directories and oversized files at the main path are never overwritten', () async {
    await Directory(mainFile().path).create();
    await expectLater(repository.load(), _failure(ChatSessionFailureKind.invalidRecord));
    await expectLater(repository.write(expectedRevision: 0, operation: _operation(0, 1)),
        _failure(ChatSessionFailureKind.invalidRecord));
    await Directory(mainFile().path).delete();
    await mainFile().writeAsBytes(Uint8List(VariableFileStore.maxBytes + 1));
    await expectLater(repository.load(), _failure(ChatSessionFailureKind.tooLarge));
    await expectLater(repository.write(expectedRevision: 0, operation: _operation(0, 1)),
        _failure(ChatSessionFailureKind.tooLarge));
    expect(await mainFile().length(), VariableFileStore.maxBytes + 1);
  });

  test('VariableStore freezes after lost ack and resets from authoritative disk', () async {
    final store = VariableStore(snapshot: await repository.load(), writer: repository);
    files.failAfter = true;
    store.set(VariableAddress.global(), 'value', 'persisted');
    expect(await store.flush(), isFalse);
    expect(store.needsReset, isTrue);
    expect(store.pendingOperationCount, 1);
    expect(store.set(VariableAddress.global(), 'value', 'rejected'), isFalse);
    expect(store.reset(await reopen().load()), isTrue);
    expect(store.pendingOperationCount, 0);
    expect(store.get(VariableAddress.global(), 'value'), 'persisted');
    files.failAfter = false;
    store.set(VariableAddress.global(), 'value', 'next');
    expect(await store.flush(), isTrue);
    expect((await reopen().load()).revision, 2);
  });

  test('automatic and explicit compaction retain receipts and restart state', () async {
    var document = GlobalVariableDocument.empty();
    final first = _operation(0, 0);
    document = document.append(first);
    // Cross many real receipt windows in memory; only the final state needs IO.
    const count = GlobalVariableDocument.maxReceipts * 8 + 3;
    for (var index = 1; index < count - 1; index++) {
      document = document.append(_operation(index, index));
      expect(document.receipts.length, lessThanOrEqualTo(GlobalVariableDocument.maxReceipts));
    }
    final last = _operation(count - 1, count - 1);
    document = document.append(last);
    await mainFile().writeAsBytes(GlobalVariableMapper.encode(document));
    await repository.compact();
    document = GlobalVariableMapper.decode(await mainFile().readAsBytes());
    expect(document.journal, isEmpty);
    expect(document.receipts, hasLength(GlobalVariableDocument.maxReceipts));
    expect(document.revision, count);
    final beforeRetry = await mainFile().readAsBytes();
    expect(await reopen().write(expectedRevision: count - 1, operation: last), count);
    expect(await mainFile().readAsBytes(), beforeRetry);
    // An evicted receipt cannot replay with its old CAS revision.
    expect(await reopen().write(expectedRevision: 0, operation: first), isNull);
    expect(await reopen().write(expectedRevision: count, operation: first), isNull);
    expect(await mainFile().readAsBytes(), beforeRetry);
    expect(await reopen().write(expectedRevision: count, operation: _operation(count, 'fresh')), count + 1);
    expect((await reopen().load()).values[VariableAddress.global()]!.entries, {'value': 'fresh'});
  });

  test('corrupt, duplicate-key and unknown-version files block loads and writes', () async {
    for (final source in [
      '{broken', '{"version":1,"version":1}',
      '{"version":99,"checkpoint":{},"journal":[],"receipts":[],"checksum":"x"}',
    ]) {
      await mainFile().writeAsString(source);
      await expectLater(repository.load(), _failure(ChatSessionFailureKind.invalidRecord));
      await expectLater(repository.write(expectedRevision: 0, operation: _operation(0, 1)),
          _failure(ChatSessionFailureKind.invalidRecord));
      expect(await mainFile().readAsString(), source);
    }
  });

  test('corrupt published data is never replaced by a valid pending document', () async {
    await repository.write(expectedRevision: 0, operation: _operation(0, 'published'));
    final pending = File.fromUri(directory.uri.resolve(VariableFileStore.pendingFileName));
    final pendingBytes = await mainFile().readAsBytes();
    await pending.writeAsBytes(pendingBytes);
    await mainFile().writeAsString('{corrupt-published');
    await expectLater(reopen().load(), _failure(ChatSessionFailureKind.invalidRecord));
    await expectLater(reopen().write(expectedRevision: 0, operation: _operation(0, 'overwrite')),
        _failure(ChatSessionFailureKind.invalidRecord));
    await expectLater(reopen().compact(), _failure(ChatSessionFailureKind.invalidRecord));
    expect(await mainFile().readAsString(), '{corrupt-published');
    expect(await pending.readAsBytes(), pendingBytes);
  });

  test('strict schema, checksum and bounded input failures redact private data', () async {
    await repository.write(expectedRevision: 0, operation: _operation(0, 'synthetic-secret'));
    final original = jsonDecode(await mainFile().readAsString()) as Map<String, dynamic>;
    for (final changed in [
      {...original, 'unexpected': true},
      {...original, 'version': 99},
      {...original, 'checksum': '0' * 64},
    ]) {
      expect(() => GlobalVariableMapper.decode(Uint8List.fromList(utf8.encode(jsonEncode(changed)))),
          _failure(ChatSessionFailureKind.invalidRecord));
    }
    expect(() => GlobalVariableMapper.decode(Uint8List(VariableFileStore.maxBytes + 1)),
        _failure(ChatSessionFailureKind.tooLarge));
    files.failBefore = true;
    try {
      await repository.write(expectedRevision: 1, operation: _operation(1, 'synthetic-secret'));
      fail('expected storage failure');
    } on ChatSessionFailure catch (error) {
      expect(error.toString(), isNot(contains('synthetic-secret')));
      expect(error.toString(), isNot(contains(directory.path)));
    }
  });
}

final class _FaultStore extends VariableFileStore {
  _FaultStore({required super.documentsDirectory});
  bool failBefore = false;
  bool failAfter = false;
  bool failStage = false;
  bool pause = false;
  final reached = Completer<void>();
  final release = Completer<void>();

  @override
  Future<File> stage(File destination, Uint8List bytes) async {
    if (failStage) {
      await super.stage(destination, Uint8List.fromList([123]));
      throw FileSystemException('synthetic-secret', destination.path);
    }
    return super.stage(destination, bytes);
  }

  @override
  Future<bool> publish(File pending, File destination, bool Function() canCommit) async {
    if (pause) {
      reached.complete();
      await release.future;
    }
    if (failBefore) {
      throw FileSystemException('synthetic-secret', destination.path);
    }
    final result = await super.publish(pending, destination, canCommit);
    if (failAfter && result) {
      throw FileSystemException('synthetic-secret', destination.path);
    }
    return result;
  }
}
