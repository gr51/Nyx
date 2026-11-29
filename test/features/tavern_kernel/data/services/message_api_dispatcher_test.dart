// 使用真实消息流和测试宿主覆盖原子提交、权限、作用域、持久回执、租约和有界输入。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_failure.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_host_port.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_view_source.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_protocol.dart';
import 'package:nyx/features/tavern_kernel/data/services/message_api_dispatcher.dart';

final class _Projection implements MessageApiProjectionPort {
  @override
  ChatMessageStream rebuild({required ChatMessageStream before,
      required List<ChatMessageRecord> messages}) => ChatMessageStream(messages: messages,
    chatMetadata: before.chatMetadata, characterVariables: before.characterVariables);
}

// Test-only storage: this is not a production v18 mapper or transaction adapter.
final class _Host implements MessageApiHostPort {
  String sessionId = 'session';
  int epoch = 1;
  int revision = 0;
  int version = MessageApiSnapshot.requiredWriteVersion;
  bool allowed = true;
  bool failSave = false;
  int commits = 0;
  Completer<void>? gate;
  final receipts = <String, MessageApiReceipt>{};
  ChatMessageStream stream = ChatMessageStream(messages: [ChatMessageRecord(
    id: 'msg-original', role: ChatMessageRole.assistant, name: 'Assistant',
    hidden: false, mes: 'original', createdAt: DateTime.utc(2026),
  )]);
  MessageApiViewSource? viewSource = MessageApiViewSource({
    'msg-original': MessageApiViewMetadata(envelopeExtra: const {},
      swipeInfoPresence: const [MessageApiSwipeInfoPresence.absent]),
  }, completeCandidateSet: true);

  void _check(MessageApiContext context, {bool write = false}) {
    context.require('chat.read.v1');
    if (write) {
      context.require('chat.write.v1');
    }
    if (!allowed) {
      throw const MessageApiFailure(MessageApiError.denied);
    }
    if (context.sessionId != sessionId || context.epoch != epoch) {
      throw const MessageApiFailure(MessageApiError.stale);
    }
    if (write && version != MessageApiSnapshot.requiredWriteVersion) {
      throw const MessageApiFailure(MessageApiError.unavailable);
    }
  }

  @override
  Future<MessageApiSnapshot> snapshot(MessageApiContext context) async {
    _check(context);
    return MessageApiSnapshot(sessionId: sessionId, epoch: epoch, revision: revision,
      writeVersion: version, stream: stream, viewSource: viewSource,
      userName: 'User', assistantName: 'Assistant');
  }

  @override
  Future<MessageApiReceipt?> replay(MessageApiOperation operation) async {
    _check(operation.context, write: true);
    final result = receipts['${operation.context.frameId}:${operation.opId}'];
    if (result != null && result.digest != operation.digest) {
      throw const MessageApiFailure(MessageApiError.invalid);
    }
    return result;
  }

  @override
  Future<MessageApiReceipt> commit(MessageApiCommit change) async {
    await gate?.future;
    final operation = change.operation;
    // Everything from here to publication is synchronous, representing the
    // owner's lock. Check replay a second time after any asynchronous prepare.
    _check(operation.context, write: true);
    final key = '${operation.context.frameId}:${operation.opId}';
    final seen = receipts[key];
    if (seen != null) {
      if (seen.digest != operation.digest) {
        throw const MessageApiFailure(MessageApiError.invalid);
      }
      return seen;
    }
    if (operation.expectedRevision != revision || !identical(change.before, stream) ||
        !identical(change.beforeViewSource, viewSource)) {
      throw const MessageApiFailure(MessageApiError.stale);
    }
    if (receipts.length >= KernelProtocol.maxOperations) {
      throw const MessageApiFailure(MessageApiError.limit);
    }
    if (failSave) {
      throw const MessageApiFailure(MessageApiError.unavailable);
    }
    final nextRevision = revision + (change.changed ? 1 : 0);
    final receipt = MessageApiReceipt(sessionId: sessionId, epoch: epoch,
      opId: operation.opId, digest: operation.digest, revision: nextRevision,
      changed: change.changed);
    receipts[key] = receipt;
    revision = nextRevision;
    stream = change.after;
    viewSource = change.afterViewSource;
    commits++;
    return receipt;
  }
}

MessageApiContext _context({String sessionId = 'session', int epoch = 1,
    Set<String> capabilities = const {'chat.read.v1', 'chat.write.v1'},
    MessageApiLease? lease}) => MessageApiContext(sessionId: sessionId, epoch: epoch,
  frameId: 'frame', capabilities: capabilities, lease: lease ?? MessageApiLease());

Matcher _failure(KernelError code) => throwsA(isA<KernelFailure>()
  .having((error) => error.code, 'code', code));

void main() {
  late _Host host;
  late MessageApiDispatcher dispatcher;
  setUp(() {
    host = _Host();
    dispatcher = MessageApiDispatcher(host: host, projection: _Projection());
  });
  tearDown(() => dispatcher.dispose());

  Future<Map<String, Object?>> set({String text = 'changed', String op = 'op',
      int revision = 0, MessageApiContext? context}) => dispatcher.dispatch('chat.messages.set',
    {'patches': [{'message_id': 0, 'message': text}]}, context: context ?? _context(),
    expectedRevision: revision, opId: op);

  test('invalid later patch and storage failure publish no partial message', () async {
    await expectLater(dispatcher.dispatch('chat.messages.set', {'patches': [
      {'message_id': 0, 'message': 'first'}, {'message_id': 3, 'message': 'last'},
    ]}, context: _context(), expectedRevision: 0, opId: 'batch'), _failure(KernelError.stale));
    host.failSave = true;
    await expectLater(set(), _failure(KernelError.unavailable));
    expect(host.stream.messages.single.mes, 'original');
    expect(host.commits, 0);
    expect(host.receipts, isEmpty);
  });

  test('one atomic commit, durable replay across dispatcher recreation, digest conflict', () async {
    final first = await set();
    expect(first, {'revision': 1, 'opId': 'op', 'changed': true});
    dispatcher.dispose();
    dispatcher = MessageApiDispatcher(host: host, projection: _Projection());
    expect(await set(), first);
    expect(host.commits, 1);
    await expectLater(set(text: 'other'), _failure(KernelError.invalid));
    await expectLater(set(op: 'new', revision: 0), _failure(KernelError.stale));
    expect(host.stream.messages.single.id, 'msg-original');
  });

  test('concurrent edits capture the same revision and only one wins CAS', () async {
    host.gate = Completer<void>();
    final first = set(op: 'one');
    final second = set(op: 'two', text: 'other');
    final results = Future.wait([first.then((_) => 'ok', onError: (_) => 'failed'),
      second.then((_) => 'ok', onError: (_) => 'failed')]);
    await Future<void>.delayed(Duration.zero);
    host.gate!.complete();
    expect(await results, containsAll(['ok', 'failed']));
    expect(host.commits, 1);
    expect(host.revision, 1);
  });

  test('denies missing grants, cross-session, cross-epoch and v16 writes', () async {
    await expectLater(set(context: _context(capabilities: {'chat.read.v1'})), _failure(KernelError.denied));
    await expectLater(set(context: _context(sessionId: 'other')), _failure(KernelError.stale));
    await expectLater(set(context: _context(epoch: 2)), _failure(KernelError.stale));
    host.version = 16;
    await expectLater(set(), _failure(KernelError.unavailable));
    final read = await dispatcher.dispatch('chat.messages.last', <String, Object?>{},
      context: _context(capabilities: {'chat.read.v1'}), expectedRevision: 0);
    expect(read['message_id'], 0);
    expect(host.commits, 0);
  });

  test('v18 writes are supported and unknown versions are refused', () async {
    expect(host.version, 18);
    expect(await set(), {'revision': 1, 'opId': 'op', 'changed': true});
    expect(host.commits, 1);

    for (final version in [16, 17, 19]) {
      host.version = version;
      await expectLater(set(text: 'unsupported', op: 'version-$version', revision: 1),
        _failure(KernelError.unavailable));
      final read = await dispatcher.dispatch('chat.messages.last', <String, Object?>{},
        context: _context(capabilities: {'chat.read.v1'}), expectedRevision: 1);
      expect(read['message_id'], 0);
      expect(host.stream.messages.single.mes, 'changed');
      expect(host.commits, 1);
      expect(host.receipts.length, 1);
    }
  });

  test('host rechecks lease and revoked grants at the eventual commit point', () async {
    final lease = MessageApiLease();
    host.gate = Completer<void>();
    final pending = set(context: _context(lease: lease));
    final rejected = expectLater(pending, _failure(KernelError.unavailable));
    await Future<void>.delayed(Duration.zero);
    lease.cancel();
    host.gate!.complete();
    await rejected;
    expect(host.commits, 0);
    host.gate = Completer<void>();
    final revoked = set(op: 'revoked');
    final denied = expectLater(revoked, _failure(KernelError.denied));
    await Future<void>.delayed(Duration.zero);
    host.allowed = false;
    host.gate!.complete();
    await denied;
    expect(host.commits, 0);
  });

  test('no-op still records a receipt without increasing revision', () async {
    expect(await set(text: 'original'), {'revision': 0, 'opId': 'op', 'changed': false});
    expect(host.receipts.length, 1);
    expect(host.revision, 0);
    expect(await set(text: 'original'), {'revision': 0, 'opId': 'op', 'changed': false});
    expect(host.commits, 1);
  });

  test('append and macro reads use current indices and hide stable identity', () async {
    await dispatcher.dispatch('chat.messages.create', {'drafts': [
      {'role': 'system', 'message': '', 'extra': {'custom': {'flag': true}}},
    ], 'options': {'insert_before': 'end'}}, context: _context(), expectedRevision: 0, opId: 'create');
    expect(host.stream.messages.last.id, startsWith('msg-api-'));
    final read = await dispatcher.dispatch('chat.messages.get', {'range': '{{lastMessageId}}',
      'options': {'role': 'system'}},
      context: _context(), expectedRevision: 1);
    final view = (read['messages']! as List).single as Map<String, Object?>;
    expect(view['message_id'], 1);
    expect(view['message'], '');
    expect(view['extra'], {'custom': {'flag': true}, 'type': 'narrator'});
    expect(view.containsKey('id'), isFalse);
    final range = await dispatcher.dispatch('chat.messages.get', {'range': '0-{{lastMessageId}}'},
      context: _context(), expectedRevision: 1);
    expect((range['messages'] as List).length, 2);
    await dispatcher.dispatch('chat.messages.delete', {'message_ids': -1},
      context: _context(), expectedRevision: 1, opId: 'delete');
    expect(host.stream.messages.length, 1);
    expect(host.commits, 2);
  });

  test('presence-only edits advance CAS and failed publication preserves source', () async {
    final before = host.stream;
    final source = host.viewSource;
    Future<Map<String, Object?>> clear(String op) => dispatcher.dispatch('chat.messages.set', {
      'patches': [<String, Object?>{'message_id': 0, 'extra': <String, Object?>{}}],
    }, context: _context(), expectedRevision: 0, opId: op);
    host.failSave = true;
    await expectLater(clear('failed'), _failure(KernelError.unavailable));
    expect(host.viewSource, same(source));
    host.failSave = false;
    expect(await clear('saved'), {'revision': 1, 'opId': 'saved', 'changed': true});
    expect(host.stream, same(before));
    expect(host.viewSource!.forRecord(before.messages.single).swipeInfoPresence,
      [MessageApiSwipeInfoPresence.value]);
    await expectLater(clear('old'), _failure(KernelError.stale));
  });

  test('selected candidate public extras survive commit switch and read without exposing archive', () async {
    final original = ChatMessageRecord(id: 'msg-selected', role: ChatMessageRole.assistant,
      name: 'Assistant', hidden: false, mes: 'first', createdAt: DateTime.utc(2026),
      swipes: const ['first', 'second'], swipeInfo: const [{'first': true}, {'second': true}],
      extra: const {'_nyx_st_jsonl': {'private': true}, 'unknown_envelope': ['keep']});
    host.stream = ChatMessageStream(messages: [original]);
    host.viewSource = MessageApiViewSource({original.id: MessageApiViewMetadata(
      envelopeExtra: const {'fallback': true}, swipeInfoPresence: const [
        MessageApiSwipeInfoPresence.value, MessageApiSwipeInfoPresence.value,
      ])}, completeCandidateSet: true);
    Future<Map<String, Object?>> read() async {
      final result = await dispatcher.dispatch('chat.messages.get', {'range': 0},
        context: _context(), expectedRevision: host.revision);
      return (result['messages']! as List).single as Map<String, Object?>;
    }
    expect((await read())['extra'], {'first': true});
    await dispatcher.dispatch('chat.messages.set', {'patches': [{
      'message_id': 0, 'swipe_id': 1, 'extra': {'type': 'narrator', 'changed': true},
    }]}, context: _context(), expectedRevision: 0, opId: 'selected');
    expect((await read())['extra'], {'type': 'narrator', 'changed': true});
    expect((await read())['role'], 'system');
    expect(host.stream.messages.single.swipeInfo.first, {'first': true});
    expect(host.stream.messages.single.extra, original.extra);
    await dispatcher.dispatch('chat.messages.set', {'patches': [{'message_id': 0, 'swipe_id': 0}]},
      context: _context(), expectedRevision: 1, opId: 'switch');
    final restored = await read();
    expect(restored['extra'], {'first': true});
    expect(restored['role'], 'assistant');
    expect(restored.containsKey('_nyx_st_jsonl'), isFalse);
    expect(restored.containsKey('id'), isFalse);
    expect(host.stream.messages.single.swipeInfo.last, {'type': 'narrator', 'changed': true});
    expect(host.viewSource!.forRecord(host.stream.messages.single).envelopeExtra, {'fallback': true});
  });

  test('snapshots without full public source refuse message views and edits', () async {
    host.viewSource = null;
    await expectLater(dispatcher.dispatch('chat.messages.get', {'range': 0},
      context: _context(), expectedRevision: 0), _failure(KernelError.unavailable));
    await expectLater(set(), _failure(KernelError.unavailable));
    expect(host.commits, 0);
  });

  test('a UI candidate window is unavailable even for an empty query or no-op write', () async {
    host.viewSource = MessageApiViewSource(host.viewSource!.byStableId,
      completeCandidateSet: false);
    for (final range in <Object>[0, 99, '{{lastMessageId}}']) {
      await expectLater(dispatcher.dispatch('chat.messages.get', {'range': range},
        context: _context(), expectedRevision: 0), _failure(KernelError.unavailable));
    }
    await expectLater(dispatcher.dispatch('chat.messages.set', {'patches': <Object?>[]},
      context: _context(), expectedRevision: 0, opId: 'partial'), _failure(KernelError.unavailable));
    expect(host.commits, 0);
    expect(host.receipts, isEmpty);
  });

  test('a private initializing formal still accepts the public lease parameter name', () {
    var checks = 0;
    final lease = MessageApiLease(checkCurrent: () { checks++; });
    lease.check();
    expect(checks, 1);
    lease.cancel();
    expect(lease.check, throwsA(isA<MessageApiFailure>()
      .having((error) => error.code, 'code', MessageApiError.unavailable)));
    expect(checks, 1);
  });

  test('rejects unknown parameters, cyclic JSON and oversized batches before commit', () async {
    await expectLater(dispatcher.dispatch('chat.messages.last', {'unexpected': true},
      context: _context(), expectedRevision: 0), _failure(KernelError.invalid));
    final cyclic = <String, Object?>{};
    cyclic['self'] = cyclic;
    await expectLater(dispatcher.dispatch('chat.messages.set', {'patches': [cyclic]},
      context: _context(), expectedRevision: 0, opId: 'cycle'), _failure(KernelError.limit));
    await expectLater(dispatcher.dispatch('chat.messages.set', {'patches': List.generate(257,
      (_) => {'message_id': 0})}, context: _context(), expectedRevision: 0, opId: 'large'),
      _failure(KernelError.limit));
    expect(host.commits, 0);
  });

  testWidgets('timeout revokes a hung write and retains its bounded pending slot', (tester) async {
    host.gate = Completer<void>();
    final pending = set();
    final rejected = expectLater(pending, _failure(KernelError.unavailable));
    await tester.pump();
    await tester.pump(KernelProtocol.timeout);
    await rejected;
    host.gate!.complete();
    await tester.pump();
    expect(host.commits, 0);
  });
}
