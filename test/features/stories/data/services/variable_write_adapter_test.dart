// 验证变量路由委托、原文档 CAS、消息与 swipe 删除、租约和运行时覆盖隔离。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/repositories/local_global_variable_repository.dart';
import 'package:nyx/features/stories/data/services/variable_file_store.dart';
import 'package:nyx/features/stories/data/services/variable_operation_digest.dart';
import 'package:nyx/features/stories/data/services/variable_write_adapter.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_document_owner.dart';
import 'package:nyx/features/stories/domain/variables/variable_store.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';

void main() {
  late Directory directory;
  late LocalGlobalVariableRepository global;
  late _Owner character;
  late _Owner chat;
  final globalAddress = VariableAddress.global();
  final characterAddress = VariableAddress.character('character-a');
  final chatAddress = VariableAddress.chat('chat-a');
  VariableAddress message(int swipe) => VariableAddress.message(
    chatId: 'chat-a', messageId: 'message-a', swipeId: swipe,
  );
  Future<VariableWriteAdapter> open({VariableWriteLease? lease}) => VariableWriteAdapter.open(
    global: global, characterOwner: character, chatOwner: chat,
    characterId: 'character-a', chatId: 'chat-a', lease: lease ?? VariableWriteLease(),
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-variable-adapter-');
    global = LocalGlobalVariableRepository(fileStore: VariableFileStore(
      documentsDirectory: () async => directory,
    ));
    character = _Owner({characterAddress});
    chat = _Owner({chatAddress, message(0), message(1)});
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('mixed writes use separate owner revisions and one mirror sequence', () async {
    final binding = await open();
    final store = VariableStore(snapshot: binding.snapshot, writer: binding);
    store.set(globalAddress, 'global', 1);
    store.set(characterAddress, 'character', 2);
    store.set(chatAddress, 'chat', 3);
    store.set(message(1), 'message', 4);
    expect(await store.flush(), isTrue);
    expect(store.revision, 4);
    expect((await global.load()).revision, 1);
    expect(character.expectedRevisions, [0]);
    expect(chat.expectedRevisions, [0, 1]);
    expect(character.lastOperation!.isOwnerBound, isTrue);
    expect(character.lastOperation!.expectedRevision, 0);
    expect(character.lastOperation!.mirrorRevision, 1);
    expect(chat.lastOperation!.expectedRevision, 1);
    expect(chat.lastOperation!.mirrorRevision, 3);
    expect(chat.values[message(1)]!.entries, {'message': 4});
    expect(chat.values[message(0)], isNull);
    expect((await open()).snapshot.revision, 4);
  });

  test('deleted message and switched/deleted swipe are decided by owner at commit', () async {
    final binding = await open();
    final store = VariableStore(snapshot: binding.snapshot, writer: binding);
    chat.pause = true;
    store.set(message(0), 'result', 1);
    final flushing = store.flush();
    await chat.reached.future;
    chat.live.remove(message(0));
    chat.release.complete();
    expect(await flushing, isFalse);
    expect(chat.revision, 0);
    expect(store.needsReset, isTrue);
    chat.pause = false;
    final next = await open();
    final operation = VariableWriteOperation.issue(expectedRevision: 0,
        address: message(1), values: VariableValues({'result': 2}));
    expect(await next.write(expectedRevision: 0, operation: operation), 1);
    expect(chat.values.keys, [message(1)]);
    chat.live.remove(message(1));
    // Even a duplicate must reach the owner for live-address rejection.
    expect(await next.write(expectedRevision: 0, operation: operation), isNull);
  });

  test('stale activation cannot commit to old session after owner awaits', () async {
    final lease = VariableWriteLease();
    final binding = await open(lease: lease);
    chat.pause = true;
    final operation = VariableWriteOperation.issue(expectedRevision: 0, address: chatAddress,
        values: VariableValues({'value': 1}));
    final writing = binding.write(expectedRevision: 0, operation: operation);
    await chat.reached.future;
    lease.revoke();
    chat.release.complete();
    expect(await writing, isNull);
    expect(chat.revision, 0);
    expect(await binding.write(expectedRevision: 0, operation: operation), isNull);
  });

  test('retained stores cannot commit after reopening even when reset locally', () async {
    final oldBinding = await open();
    final oldStore = VariableStore(snapshot: oldBinding.snapshot, writer: oldBinding);
    oldStore.set(chatAddress, 'value', 'old');
    oldBinding.lease.revoke();
    final newBinding = await open();
    final newStore = VariableStore(snapshot: newBinding.snapshot, writer: newBinding);
    newStore.set(chatAddress, 'value', 'new');
    expect(await newStore.flush(), isTrue);
    expect(await oldStore.flush(), isFalse);
    expect(oldStore.revision, 0);
    expect(oldStore.reset(newBinding.snapshot), isTrue);
    oldStore.set(chatAddress, 'value', 'old-after-reset');
    expect(await oldStore.flush(), isFalse);
    expect(chat.values[chatAddress]!.entries, {'value': 'new'});
    expect(chat.revision, 1);
    expect(newStore.revision, 1);
  });

  test('foreign sessions and missing delegates fail closed without global writes', () async {
    final binding = await VariableWriteAdapter.open(global: global,
        characterId: 'character-a', chatId: 'chat-a', lease: VariableWriteLease());
    for (final address in [chatAddress, characterAddress,
      VariableAddress.chat('chat-b'),
      VariableAddress.message(chatId: 'chat-b', messageId: 'message-a', swipeId: 0),
    ]) {
      expect(await binding.write(expectedRevision: 0, operation: VariableWriteOperation.issue(
        expectedRevision: 0, address: address, values: VariableValues({'value': true}),
      )), isNull);
    }
    expect((await global.load()).revision, 0);
    expect(await directory.list().isEmpty, isTrue);
  });

  test('owner lost ack, conflicting opId and competing mirror require durable reload', () async {
    final first = await open();
    final second = await open();
    final operation = VariableWriteOperation.issue(expectedRevision: 0, address: chatAddress,
        values: VariableValues({'value': 1}));
    chat.failAfter = true;
    await expectLater(first.write(expectedRevision: 0, operation: operation),
        throwsA(isA<ChatSessionFailure>()));
    chat.failAfter = false;
    expect(await first.write(expectedRevision: 0, operation: operation), 1);
    expect(chat.revision, 1);
    expect(await first.write(expectedRevision: 0, operation: VariableWriteOperation(
      opId: operation.opId, address: chatAddress, values: VariableValues({'value': 2}),
    )), isNull);
    final stale = VariableStore(snapshot: second.snapshot, writer: second);
    stale.set(chatAddress, 'value', 9);
    expect(await stale.flush(), isFalse);
    expect(stale.needsReset, isTrue);
    final reloaded = await open();
    expect(reloaded.snapshot.values[chatAddress]!.entries, {'value': 1});
    expect(reloaded.snapshot.revision, 1);
  });

  test('uncertain and duplicate mappings preserve distinct owner and mirror revisions', () async {
    await _seedOwner(character, characterAddress, 7);
    await _seedOwner(chat, chatAddress, 19);
    final binding = await open();
    final operation = VariableWriteOperation.issue(expectedRevision: 26,
        address: chatAddress, values: VariableValues({'value': 'chat'}));
    chat.failAfter = true;
    await expectLater(binding.write(expectedRevision: 26, operation: operation),
        throwsA(isA<ChatSessionFailure>()));
    final ownerOperation = chat.lastOperation!;
    expect(ownerOperation.expectedRevision, 19);
    expect(ownerOperation.mirrorRevision, 26);
    expect(binding.snapshot.revision, 26);
    expect(chat.revision, 20);
    final changed = VariableWriteOperation(opId: operation.opId,
        address: chatAddress, values: VariableValues({'value': 'changed'}));
    expect(await binding.write(expectedRevision: 26, operation: changed), isNull);
    expect(await binding.write(expectedRevision: 27, operation: operation), isNull);
    expect(await binding.write(expectedRevision: 26,
        operation: VariableWriteOperation.issue(expectedRevision: 26,
          address: characterAddress, values: VariableValues({'value': 'other'}))), isNull);
    expect(character.expectedRevisions, isEmpty);
    chat.failAfter = false;
    expect(await binding.write(expectedRevision: 26, operation: operation), 27);
    expect(chat.revision, 20);
    expect(chat.expectedRevisions, [19, 19]);
    expect(await binding.write(expectedRevision: 27,
        operation: VariableWriteOperation.issue(expectedRevision: 27,
          address: characterAddress, values: VariableValues({'value': 'character'}))), 28);
    expect(character.expectedRevisions, [7]);
    expect(await binding.write(expectedRevision: 26, operation: operation), 27);
    expect(binding.snapshot.revision, 28);
    expect(chat.revision, 20);
    // The adapter accepts mirror identities only; owner IDs are not rebindable.
    expect(await binding.write(expectedRevision: 19, operation: ownerOperation), isNull);
    binding.lease.revoke();
    expect(await binding.write(expectedRevision: 26, operation: operation), isNull);
    final next = await open();
    expect(next.snapshot.revision, 28);
    expect(await next.write(expectedRevision: 26, operation: operation), isNull);
    expect(await next.write(expectedRevision: 28, operation: operation), isNull);
  });

  test('global owner retries retain their mapping after other owner advances', () async {
    await _seedOwner(character, characterAddress, 2);
    await _seedOwner(chat, chatAddress, 5);
    final binding = await open();
    final operation = VariableWriteOperation.issue(expectedRevision: 7,
        address: globalAddress, values: VariableValues({'value': 'global'}));
    expect(await binding.write(expectedRevision: 7, operation: operation), 8);
    expect((await global.load()).revision, 1);
    expect(await binding.write(expectedRevision: 8,
        operation: VariableWriteOperation.issue(expectedRevision: 8,
          address: characterAddress, values: VariableValues({'value': 'character'}))), 9);
    await global.compact();
    expect(await binding.write(expectedRevision: 7, operation: operation), 8);
    expect(binding.snapshot.revision, 9);
    expect((await global.load()).revision, 1);
    expect(await binding.write(expectedRevision: 9, operation: operation), isNull);
    binding.lease.revoke();
    final next = await open();
    expect(next.snapshot.revision, 9);
    expect(await next.write(expectedRevision: 7, operation: operation), isNull);
    final store = VariableStore(snapshot: next.snapshot, writer: next);
    store.set(globalAddress, 'value', 'next');
    expect(await store.flush(), isTrue);
    expect(store.revision, 10);
    expect((await global.load()).revision, 2);
  });

  test('many receipt windows never block fresh writes or permit expired replay', () async {
    await _seedOwner(character, characterAddress, 3);
    await _seedOwner(chat, chatAddress, 6);
    final binding = await open();
    final first = VariableWriteOperation.issue(expectedRevision: 9,
        address: chatAddress, values: VariableValues({'count': 0}));
    expect(await binding.write(expectedRevision: 9, operation: first), 10);
    final firstOwner = chat.lastOperation!;
    const count = VariableWriteAdapter.maxReceipts * 6 + 1;
    late VariableWriteOperation last;
    for (var index = 1; index < count; index++) {
      final mirror = 9 + index;
      last = VariableWriteOperation.issue(expectedRevision: mirror,
          address: chatAddress, values: VariableValues({'count': index}));
      expect(await binding.write(expectedRevision: mirror, operation: last), mirror + 1);
      expect(chat.receipts.length, lessThanOrEqualTo(256));
    }
    final revision = 9 + count;
    expect(await binding.write(expectedRevision: revision - 1, operation: last), revision);
    expect(binding.snapshot.revision, revision);
    expect(await binding.write(expectedRevision: 9, operation: first), isNull);
    expect(await binding.write(expectedRevision: revision, operation: first), isNull);
    expect(await chat.write(expectedRevision: 6, operation: firstOwner,
        digest: variableOperationDigest(firstOwner), lease: binding.lease), isNull);
    expect(await chat.write(expectedRevision: chat.revision, operation: firstOwner,
        digest: variableOperationDigest(firstOwner), lease: binding.lease), isNull);
    expect(chat.values[chatAddress]!.entries, {'count': count - 1});
    binding.lease.revoke();
    final next = await open();
    expect(next.snapshot.revision, revision);
    final fresh = VariableWriteOperation.issue(expectedRevision: revision,
        address: chatAddress, values: VariableValues({'count': 'fresh'}));
    expect(await binding.write(expectedRevision: revision, operation: fresh), isNull);
    expect(await next.write(expectedRevision: revision, operation: fresh), revision + 1);
    expect(chat.values[chatAddress]!.entries, {'count': 'fresh'});
  });

  test('aggregate capacity is checked before the owner is invoked', () async {
    for (var index = 0; index < VariableSnapshot.maxTables - 1; index++) {
      final address = VariableAddress.message(chatId: 'chat-a', messageId: 'm-$index', swipeId: 0);
      chat.live.add(address);
      chat.values[address] = VariableValues(const {});
    }
    final binding = await open();
    final operation = VariableWriteOperation.issue(expectedRevision: 0,
        address: characterAddress, values: VariableValues({'overflow': true}));
    await expectLater(binding.write(expectedRevision: 0, operation: operation),
        throwsA(isA<ChatSessionFailure>().having((failure) => failure.kind,
          'kind', ChatSessionFailureKind.tooLarge)));
    expect(character.expectedRevisions, isEmpty);
    expect(character.revision, 0);
    expect(binding.snapshot.revision, 0);
    final existing = chat.values.keys.first;
    expect(await binding.write(expectedRevision: 0,
        operation: VariableWriteOperation.issue(expectedRevision: 0,
          address: existing, values: VariableValues({'fits': true}))), 1);
  });

  test('global character script chat merge keeps runtime data off every disk owner', () async {
    final binding = await open();
    final runtime = _Runtime();
    final store = VariableStore(snapshot: binding.snapshot, writer: binding, runtime: runtime);
    store.replace(globalAddress, {'winner': 'global', 'globalOnly': 1});
    expect(store.mergedScript(characterId: 'character-a', scriptId: 'script', chatId: 'chat-a')['winner'],
        'global');
    store.replace(characterAddress, {'winner': 'character', 'characterOnly': 2});
    expect(store.mergedScript(characterId: 'character-a', scriptId: 'script', chatId: 'chat-a')['winner'],
        'character');
    store.replaceScriptRuntimeValues('script', {'winner': 'script', 'runtimeSecret': true});
    expect(store.mergedScript(characterId: 'character-a', scriptId: 'script', chatId: 'chat-a')['winner'],
        'script');
    store.replaceExtensionRuntimeValues('extension', {'extensionSecret': true});
    store.replace(chatAddress, {'winner': 'chat'});
    expect(store.mergedScript(characterId: 'character-a', scriptId: 'script', chatId: 'chat-a'), {
      'winner': 'chat', 'globalOnly': 1, 'characterOnly': 2, 'runtimeSecret': true,
    });
    expect(store.pendingOperationCount, 3);
    expect(await store.flush(), isTrue);
    for (final snapshot in [await global.load(), await character.load(), await chat.load()]) {
      for (final values in snapshot.values.values) {
        expect(values.entries.containsKey('runtimeSecret'), isFalse);
        expect(values.entries.containsKey('extensionSecret'), isFalse);
      }
    }
    final disk = await File.fromUri(directory.uri.resolve(VariableFileStore.fileName)).readAsString();
    expect(disk, isNot(contains('runtimeSecret')));
    expect(disk, isNot(contains('extensionSecret')));
  });
}

Future<void> _seedOwner(_Owner owner, VariableAddress address, int count) async {
  final lease = VariableWriteLease();
  for (var index = 0; index < count; index++) {
    final operation = VariableWriteOperation.issue(expectedRevision: index,
        address: address, values: VariableValues(const {})).bindToOwner(index);
    expect(await owner.write(expectedRevision: index, operation: operation,
        digest: variableOperationDigest(operation), lease: lease), index + 1);
  }
  owner.expectedRevisions.clear();
  lease.revoke();
}

/// Synthetic original owner: this is intentionally only a test fixture.
final class _Owner implements VariableDocumentOwner {
  _Owner(this.live);
  final Set<VariableAddress> live;
  final values = <VariableAddress, VariableValues>{};
  final receipts = <String, ({String digest, int expected})>{};
  final expectedRevisions = <int>[];
  int revision = 0;
  bool pause = false;
  bool failAfter = false;
  final reached = Completer<void>();
  final release = Completer<void>();
  VariableWriteOperation? lastOperation;

  @override
  Future<VariableSnapshot> load() async => VariableSnapshot.fromValues(
    revision: revision,
    values: {for (final entry in values.entries) if (live.contains(entry.key)) entry.key: entry.value},
  );

  @override
  Future<int?> write({required int expectedRevision, required VariableWriteOperation operation,
      required String digest, required VariableWriteLease lease}) async {
    expectedRevisions.add(expectedRevision);
    if (pause) {
      reached.complete();
      await release.future;
    }
    if (!lease.isActive || !live.contains(operation.address) ||
        !operation.isOwnerBound || operation.expectedRevision != expectedRevision ||
        variableOperationDigest(operation) != digest) {
      return null;
    }
    final prior = receipts[operation.opId];
    if (prior != null) {
      return prior.digest == digest && prior.expected == expectedRevision ? expectedRevision + 1 : null;
    }
    if (expectedRevision != revision) {
      return null;
    }
    values[operation.address] = operation.values;
    receipts[operation.opId] = (digest: digest, expected: expectedRevision);
    if (receipts.length > 256) {
      receipts.remove(receipts.keys.first);
    }
    lastOperation = operation;
    revision++;
    if (failAfter) {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
    return revision;
  }
}

final class _Runtime implements RuntimeVariablePort {
  final scripts = <String, Map<String, Object?>>{};
  final extensions = <String, Map<String, Object?>>{};
  @override
  Map<String, Object?> readScript(String instanceId) => scripts[instanceId] ?? const {};
  @override
  Map<String, Object?> readExtension(String instanceId) => extensions[instanceId] ?? const {};
  @override
  bool replaceScript(String instanceId, Map<String, Object?> values) {
    scripts[instanceId] = values;
    return true;
  }
  @override
  bool replaceExtension(String instanceId, Map<String, Object?> values) {
    extensions[instanceId] = values;
    return true;
  }
}
