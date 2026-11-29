// 验证 v16 严格回复结构、v15 只读迁移、逐条边界与替代回复中断恢复。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_pin.dart';
import 'package:nyx/features/stories/domain/models/chat_routing.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import '../../../../support/chat_session_storage_fixture.dart';

ChatSessionSnapshot _decode(Map<String, Object?> document, {bool recover = true}) =>
  ChatSessionMapper.decode(utf8.encode(jsonEncode(document)), fileId: 'session-synthetic-1',
    recoverInterrupted: recover);

void main() {
  Map<String, dynamic> document() => v16SessionDocument(storageSnapshot(turns: [
    ChatTurn.withReplies(id: 'turn-1', userText: 'question', selectedReply: 1, replies: [
      ChatReply(text: 'first', status: ChatTurnStatus.complete),
      ChatReply(text: 'partial', status: ChatTurnStatus.failed, failure: ChatFailureKind.timeout),
    ]),
  ]));

  test('v16 has exact turn and reply keys and round trips every alternative', () {
    final value = document();
    expect(value['version'], 16);
    final turn = (value['turns'] as List).single as Map;
    expect(turn.keys, unorderedEquals(['id', 'userText', 'userVisibility',
      'assistantVisibility', 'replies', 'selectedReply']));
    expect((turn['replies'] as List).first.keys, unorderedEquals([
      'assistantText', 'status', 'failure', 'routing', 'resources', 'sampling']));
    final restored = _decode(value);
    expect(restored.turns.single.selectedReply, 1);
    expect(restored.turns.single.replies.map((reply) => reply.text), ['first', 'partial']);
    expect(restored.turns.single.failure, ChatFailureKind.timeout);
  });

  test('v15 flat reply remains readable and writes v18 exclusively', () {
    final old = ChatSessionMapper.encode(storageSnapshot());
    flattenReplyFields(old);
    old['version'] = 15;
    final result = _decode(old);
    expect(result.turns.single.replies, hasLength(1));
    expect(result.turns.single.assistantText, '合成回复');
    expect(ChatSessionMapper.encode(result)['version'], ChatSessionMapper.currentVersion);
    old['selectedReply'] = 0;
    expect(() => _decode(old), throwsA(isA<ChatSessionFailure>()));
  });

  test('every reply retains its own frozen metadata and recovers pending routing', () {
    const reference = ModelReference(providerId: 'provider', modelId: 'model');
    final source = storageSnapshot(turns: [
      ChatTurn.withReplies(id: 'turn-1', userText: 'question', replies: [
        ChatReply(text: 'visible', status: ChatTurnStatus.complete,
          sampling: const SamplingParameters(maxTokens: 100)),
        ChatReply(text: 'interrupted',
          sampling: const SamplingParameters(temperature: 0.4, maxTokens: 200),
          resourcePins: const [ChatResourcePin(kind: ResourceKind.worldbook, id: 'book', revision: 2)],
          routing: ChatTurnRouting(target: const DirectModelTarget(reference),
            strategy: ModelRoutingStrategy.manual, attempts: const [
              ChatRouteAttempt(reference: reference, result: ChatRouteResult.pending),
            ])),
      ]),
    ]);
    final turn = _decode(ChatSessionMapper.encode(source)).turns.single;
    expect(turn.selectedReply, 0);
    expect(turn.sampling!.maxTokens, 100);
    final interrupted = turn.replies.last;
    expect(interrupted.status, ChatTurnStatus.stopped);
    expect(interrupted.sampling!.temperature, 0.4);
    expect(interrupted.resourcePins!.single.revision, 2);
    expect(interrupted.routing!.attempts.single.result, ChatRouteResult.interrupted);
    expect(interrupted.routing!.attempts.single.failure!.kind, ChatFailureKind.interrupted);
  });

  final invalid = <String, void Function(Map<dynamic, dynamic>)>{
    'empty replies': (turn) => turn['replies'] = [],
    'not a list': (turn) => turn['replies'] = {},
    'negative selected': (turn) => turn['selectedReply'] = -1,
    'out of range selected': (turn) => turn['selectedReply'] = 2,
    'fractional selected': (turn) => turn['selectedReply'] = 0.0,
    'old flat field': (turn) => turn['assistantText'] = 'injected',
    'unknown reply field': (turn) => turn['replies'][0]['private'] = 'injected',
    'missing required reply field': (turn) => (turn['replies'][0] as Map).remove('sampling'),
    'deleted variants': (turn) => turn['assistantVisibility'] = 'deleted',
  };
  for (final entry in invalid.entries) {
    test('rejects ${entry.key}', () {
      final value = document();
      entry.value((value['turns'] as List).single as Map);
      expect(() => _decode(value), throwsA(isA<ChatSessionFailure>().having(
        (failure) => failure.kind, 'kind', ChatSessionFailureKind.invalidRecord)));
    });
  }

  test('reply count and each unselected body stay bounded', () {
    final value = document();
    final turn = (value['turns'] as List).single as Map;
    final replies = turn['replies'] as List;
    turn['replies'] = List.filled(17, replies.first);
    expect(() => _decode(value), throwsA(isA<ChatSessionFailure>().having(
      (failure) => failure.kind, 'kind', ChatSessionFailureKind.tooLarge)));
    turn['replies'] = replies;
    (replies.first as Map)['assistantText'] = 'x' * (ChatSessionMapper.maxAssistantText + 1);
    expect(() => _decode(value), throwsA(isA<ChatSessionFailure>().having(
      (failure) => failure.kind, 'kind', ChatSessionFailureKind.tooLarge)));
  });

  test('empty pending alternative is dropped without restoring a draft', () {
    final source = storageSnapshot(draft: '', turns: [
      ChatTurn.withReplies(id: 'turn-1', userText: 'question', selectedReply: 2, replies: [
        ChatReply(text: 'first', status: ChatTurnStatus.complete),
        ChatReply(text: 'second', status: ChatTurnStatus.complete), ChatReply(),
      ]),
    ]);
    final restored = _decode(ChatSessionMapper.encode(source));
    expect(restored.turns.single.replies, hasLength(2));
    expect(restored.turns.single.selectedReply, 1);
    expect(restored.draft, isEmpty);
    expect(restored.restoredTurnId, isNull);
    expect(restored.wasInterrupted, isTrue);
    expect(restored.failure, ChatFailureKind.interrupted);
    expect(_decode(ChatSessionMapper.encode(restored)).wasInterrupted, isFalse);
  });

  test('partial selected and nonselected generating replies are interrupted', () {
    final source = storageSnapshot(draft: 'keep draft', turns: [
      ChatTurn.withReplies(id: 'turn-1', userText: 'question', selectedReply: 1, replies: [
        ChatReply(), ChatReply(text: 'partial'),
      ]),
    ]);
    final raw = _decode(ChatSessionMapper.encode(source), recover: false);
    expect(raw.turns.single.replies.first.status, ChatTurnStatus.generating);
    final restored = _decode(ChatSessionMapper.encode(source));
    expect(restored.turns.single.replies.map((reply) => reply.status),
      everyElement(ChatTurnStatus.stopped));
    expect(restored.turns.single.replies.map((reply) => reply.failure),
      everyElement(ChatFailureKind.interrupted));
    expect(restored.draft, 'keep draft');
    expect(restored.restoredTurnId, isNull);
  });

  test('empty first selection is clamped after removal without changing an existing draft', () {
    final source = storageSnapshot(draft: 'keep', turns: [
      ChatTurn.withReplies(id: 'turn-1', userText: 'question', replies: [
        ChatReply(), ChatReply(text: 'survivor', status: ChatTurnStatus.complete),
      ]),
    ]);
    final restored = _decode(ChatSessionMapper.encode(source));
    expect(restored.turns.single.selectedReply, 0);
    expect(restored.turns.single.assistantText, 'survivor');
    expect(restored.draft, 'keep');
    expect(restored.restoredTurnId, isNull);
    expect(restored.wasInterrupted, isTrue);
  });

  test('unselected interruption is saved without changing the visible banner or draft', () {
    final source = storageSnapshot(draft: '', turns: [
      ChatTurn.withReplies(id: 'turn-1', userText: 'question', replies: [
        ChatReply(text: 'complete', status: ChatTurnStatus.complete), ChatReply(),
      ]),
    ]);
    final restored = _decode(ChatSessionMapper.encode(source));
    expect(restored.turns.single.assistantText, 'complete');
    expect(restored.turns.single.replies.last.status, ChatTurnStatus.stopped);
    expect(restored.turns.single.replies.last.failure, ChatFailureKind.interrupted);
    expect(restored.failure, isNull);
    expect(restored.draft, isEmpty);
    expect(restored.restoredTurnId, isNull);
    expect(restored.wasInterrupted, isTrue);
    expect(_decode(ChatSessionMapper.encode(restored)).wasInterrupted, isFalse);
  });

  for (final status in [ChatTurnStatus.generating, ChatTurnStatus.complete]) {
    test('v16 preserves restored marker through regeneration ${status.name}', () {
      final source = storageSnapshot(draft: 'question', restoredTurnId: 'turn-1', turns: [
        ChatTurn.withReplies(id: 'turn-1', userText: 'question', replies: [
          ChatReply(text: status == ChatTurnStatus.complete ? 'answer' : '', status: status),
        ]),
      ]);
      final document = ChatSessionMapper.encode(source);
      expect(_decode(document, recover: false).restoredTurnId, 'turn-1');
      flattenReplyFields(document);
      document['version'] = 15;
      expect(() => _decode(document), throwsA(isA<ChatSessionFailure>()));
    });
  }

  test('all alternatives remain subject to the unchanged total byte limit', () {
    final source = storageSnapshot(turns: [
      ChatTurn.withReplies(id: 'turn-1', userText: 'question', replies: [
        for (var index = 0; index < ChatTurn.maxReplies; index++)
          ChatReply(text: 'x' * ChatSessionMapper.maxAssistantText, status: ChatTurnStatus.complete),
      ]),
    ]);
    expect(() => ChatSessionMapper.encodeBytes(source), throwsA(isA<ChatSessionFailure>().having(
      (failure) => failure.kind, 'kind', ChatSessionFailureKind.tooLarge)));
  });
}
