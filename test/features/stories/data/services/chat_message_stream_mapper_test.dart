// 验证历史会话迁移、当前消息流往返、候选状态保留和严格输入边界。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_pin.dart';
import 'package:nyx/features/stories/domain/models/chat_routing.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

import '../../../../support/chat_session_storage_fixture.dart';

const _id = 'session-synthetic-1';
Map<String, dynamic> copy(Map<String, Object?> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
Map<String, dynamic> legacy(int version) {
  final d = copy(legacySessionDocument(storageSnapshot()));
  if (version < 15) {
    stripSamplingFields(d);
  }
  if (version < 14) {
    d.remove('characterOverrides');
  }
  if (version < 13) {
    d.remove('sessionNote');
  }
  if (version < 12) {
    d.remove('customTitle');
  }
  if (version < 11) {
    d.remove('worldbookSettings');
  }
  if (version < 10) {
    d.remove('openingVisibility');
    for (final raw in d['turns'] as List) {
      (raw as Map).remove('userVisibility');
      raw.remove('assistantVisibility');
    }
  }
  if (version < 9) {
    d.remove('worldbookTiming');
  }
  if (version < 8) {
    (d['resources'] as Map).remove('characterWorldbook');
  }
  if (version < 7) {
    d.remove('personaId');
  }
  if (version < 6) {
    for (final key in [
      'systemPrompt',
      'postHistoryInstructions',
      'messageExample',
      'alternateGreetings',
      'depthPrompt',
    ]) {
      (d['character'] as Map).remove(key);
    }
  }
  if (version < 5) {
    d.remove('pluginGrants');
    final resources = d['resources'] as Map;
    resources['plugins'] = resources.remove('quickPhrases');
  }
  if (version < 4) {
    d.remove('resources');
    for (final raw in d['turns'] as List) {
      (raw as Map).remove('resources');
    }
  }
  if (version < 3) {
    d.remove('modelTarget');
    d.remove('appearance');
  }
  if (version < 2) {
    d.remove('routingCursors');
    for (final raw in d['turns'] as List) {
      (raw as Map).remove('routing');
    }
  }
  d['version'] = version;
  return d;
}

Map<String, dynamic> v16() {
  final document = legacy(15)..['version'] = 16;
  document['turns'] = <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 'turn-1',
      'userText': 'question',
      'userVisibility': 'folded',
      'assistantVisibility': 'visible',
      'selectedReply': 1,
      'replies': <Map<String, dynamic>>[
        <String, dynamic>{
          'assistantText': 'first',
          'status': 'failed',
          'failure': 'request',
          'routing': null,
          'resources': null,
          'sampling': null,
        },
        <String, dynamic>{
          'assistantText': 'selected',
          'status': 'complete',
          'failure': null,
          'routing': null,
          'resources': null,
          'sampling': null,
        },
      ],
    },
  ];
  return document;
}

ChatSessionSnapshot decode(Map<String, dynamic> d, {bool recover = false}) =>
    ChatSessionMapper.decode(
      utf8.encode(jsonEncode(d)),
      fileId: _id,
      recoverInterrupted: recover,
    );
Matcher failure(ChatSessionFailureKind kind) =>
    throwsA(isA<ChatSessionFailure>().having((e) => e.kind, 'kind', kind));
void main() {
  for (var v = 1; v <= 15; v++) {
    test('legacy v$v reads and writes the current version with stable IDs', () {
      final d = legacy(v);
      final a = decode(d);
      final b = decode(d);
      expect(
        (d['character'] as Map).containsKey('hasEmbeddedScripts'),
        isFalse,
      );
      expect(a.character.hasEmbeddedScripts, isFalse);
      expect(a.turns.single.assistantText, '合成回复');
      expect(
        a.messageStream.messages.map((m) => m.id),
        b.messageStream.messages.map((m) => m.id),
      );
      final encoded = ChatSessionMapper.encode(a);
      expect(encoded['version'], ChatSessionMapper.currentVersion);
      expect(encoded.containsKey('turns'), isFalse);
      expect(encoded.containsKey('opening'), isFalse);
      final result = decode(copy(encoded));
      expect(result.turns.single.id, 'turn-1');
      expect(result.opening, a.opening);
      expect(ChatSessionMapper.encode(result), encoded);
      d['messages'] = [];
      expect(() => decode(d), failure(ChatSessionFailureKind.invalidRecord));
    });
    test('legacy v$v rejects the v17 optional script marker', () {
      final d = legacy(v);
      (d['character'] as Map)['hasEmbeddedScripts'] = true;
      expect(() => decode(d), failure(ChatSessionFailureKind.invalidRecord));
    });
  }
  test(
    'v16 maps replies into swipes and writes the current version reversibly',
    () {
      final d = v16();
      final s = decode(d);
      final m = s.messageStream.messages.last;
      expect(
        (d['character'] as Map).containsKey('hasEmbeddedScripts'),
        isFalse,
      );
      expect(s.character.hasEmbeddedScripts, isFalse);
      expect(m.swipes, ['first', 'selected']);
      expect(m.swipeId, 1);
      expect(m.mes, 'selected');
      expect(m.swipeInfo.first['failure'], 'request');
      expect(s.turns.single.userVisibility, ChatMessageVisibility.folded);
      expect(m.variables, [{}, {}]);
      final encoded = ChatSessionMapper.encode(s);
      expect(encoded['version'], ChatSessionMapper.currentVersion);
      expect(ChatSessionMapper.encode(decode(copy(encoded))), encoded);
    },
  );
  test('v16 rejects the v17 optional script marker', () {
    final d = v16();
    (d['character'] as Map)['hasEmbeddedScripts'] = true;
    expect(() => decode(d), failure(ChatSessionFailureKind.invalidRecord));
  });
  test(
    'v16 hidden and deleted states and selected interrupted reply survive',
    () {
      final d = v16();
      final t = (d['turns'] as List).single as Map;
      t['assistantVisibility'] = 'hidden';
      expect(decode(d).messageStream.messages.last.hidden, isTrue);
      t['assistantVisibility'] = 'deleted';
      t['replies'] = [
        <String, dynamic>{
          'assistantText': '',
          'status': 'complete',
          'failure': null,
          'routing': null,
          'resources': null,
          'sampling': null,
        },
      ];
      t['selectedReply'] = 0;
      final deleted = ChatSession.fromSnapshot(decode(d)).snapshot();
      expect(deleted.messageStream.messages.last.swipes, ['']);
      expect(deleted.messageStream.messages.last.swipeId, 0);
      expect(
        ChatSessionMapper.encode(
          decode(copy(ChatSessionMapper.encode(deleted))),
        ),
        ChatSessionMapper.encode(deleted),
      );
      final d2 = v16();
      final t2 = (d2['turns'] as List).single as Map;
      final r = t2['replies'][1] as Map;
      r['status'] = 'generating';
      r['assistantText'] = 'partial';
      d2['draft'] = '';
      final recovered = decode(d2, recover: true);
      expect(recovered.turns.single.status, ChatTurnStatus.stopped);
      expect(recovered.wasInterrupted, isTrue);
      expect(recovered.messageStream.messages.last.swipes, [
        'first',
        'partial',
      ]);
      expect(recovered.draft, 'question');
      final saved = decode(
        copy(ChatSessionMapper.encode(recovered)),
        recover: true,
      );
      expect(saved.turns.single.status, ChatTurnStatus.stopped);
      expect(saved.wasInterrupted, isFalse);
      expect(saved.messageStream.messages.last.swipeId, 1);
    },
  );
  test(
    'v16 retains each candidate frozen sampling and resource provenance',
    () {
      const sampling = SamplingParameters(
        temperature: 0.4,
        omitMaxTokens: true,
      );
      final legacyTurn =
          (legacySessionDocument(
                        storageSnapshot(
                          turns: const [
                            ChatTurn(
                              id: 'turn-1',
                              userText: 'question',
                              assistantText: 'selected',
                              status: ChatTurnStatus.complete,
                              sampling: sampling,
                              resourcePins: [
                                ChatResourcePin(
                                  kind: ResourceKind.preset,
                                  id: 'preset',
                                  revision: 7,
                                ),
                              ],
                            ),
                          ],
                        ),
                      )['turns']
                      as List)
                  .single
              as Map;
      final document = v16();
      final selected = document['turns'][0]['replies'][1] as Map;
      selected['sampling'] = legacyTurn['sampling'];
      selected['resources'] = legacyTurn['resources'];
      final snapshot = decode(document);
      expect(snapshot.turns.single.sampling, sampling);
      expect(snapshot.turns.single.resourcePins!.single.revision, 7);
      final message = snapshot.messageStream.messages.last;
      expect(message.swipeInfo.first['sampling'], isNull);
      expect(message.swipeInfo.last['sampling'], legacyTurn['sampling']);
      expect(message.swipeInfo.last['resources'], legacyTurn['resources']);
      expect(
        ChatSessionMapper.encode(
          decode(copy(ChatSessionMapper.encode(snapshot))),
        ),
        ChatSessionMapper.encode(snapshot),
      );
    },
  );
  test(
    'v16 retains routing provenance in the selected projection and swipe info',
    () {
      const reference = ModelReference(
        providerId: 'old-provider',
        modelId: 'old-model',
      );
      final routing = ChatTurnRouting(
        target: const DirectModelTarget(reference),
        strategy: ModelRoutingStrategy.manual,
        attempts: const [
          ChatRouteAttempt(
            reference: reference,
            result: ChatRouteResult.complete,
          ),
        ],
      );
      final legacyTurn =
          (legacySessionDocument(
                        storageSnapshot(
                          turns: [
                            ChatTurn(
                              id: 'turn-1',
                              userText: 'question',
                              assistantText: 'selected',
                              status: ChatTurnStatus.complete,
                              routing: routing,
                            ),
                          ],
                        ),
                      )['turns']
                      as List)
                  .single
              as Map;
      final document = v16();
      document['turns'][0]['replies'][1]['routing'] = legacyTurn['routing'];
      final snapshot = decode(document);
      expect(
        snapshot.turns.single.routing!.attempts.single.reference,
        reference,
      );
      expect(
        snapshot.messageStream.messages.last.swipeInfo.first['routing'],
        isNull,
      );
      expect(
        snapshot.messageStream.messages.last.selectedInfo['routing'],
        legacyTurn['routing'],
      );
      expect(
        ChatSessionMapper.encode(
          decode(copy(ChatSessionMapper.encode(snapshot))),
        ),
        ChatSessionMapper.encode(snapshot),
      );
    },
  );
  test('legacy release ranges round trip under the same serialized keys for every candidate', () {
    final document = copy(
      ChatSessionMapper.encode(
        storageSnapshot(
          turns: [
            ChatTurn.withReplies(
              id: 'turn-1',
              userText: 'question',
              selectedReply: 1,
              replies: const [
                ChatReply(text: 'first body', status: ChatTurnStatus.complete),
                ChatReply(text: 'second body', status: ChatTurnStatus.complete),
              ],
            ),
          ],
        ),
      ),
    );
    final states = document['turnLinks'][0]['replyStates'] as List;
    states[0]['mvuRanges'] = [
      {'start': 0, 'end': 2},
      {'start': 4, 'end': 8},
    ];
    states[1]['mvuRanges'] = [
      {'start': 1, 'end': 6},
    ];
    final snapshot = decode(document);
    expect(snapshot.turns.single.selectedReply, 1);
    expect(snapshot.turns.single.replies[0].variableReleaseRanges, [
      (start: 0, end: 2),
      (start: 4, end: 8),
    ]);
    expect(snapshot.turns.single.replies[1].variableReleaseRanges, [
      (start: 1, end: 6),
    ]);
    expect(ChatSessionMapper.encode(snapshot), document);
    expect(
      ChatSessionMapper.encode(
        decode(copy(ChatSessionMapper.encode(snapshot))),
      ),
      document,
    );

    final session = ChatSession.fromSnapshot(snapshot);
    session.updateTurn('turn-1', (turn) => turn.selectReply(0));
    final restored = decode(copy(ChatSessionMapper.encode(session.snapshot())));
    expect(restored.turns.single.selectedReply, 0);
    expect(
      restored.turns.single.replies[0].variableReleaseRanges,
      snapshot.turns.single.replies[0].variableReleaseRanges,
    );
    expect(
      restored.turns.single.replies[1].variableReleaseRanges,
      snapshot.turns.single.replies[1].variableReleaseRanges,
    );
  });
  test('legacy single release range converts in the data layer and empty marker stays unreleased', () {
    final document = copy(
      ChatSessionMapper.encode(
        storageSnapshot(
          turns: [
            ChatTurn.withReplies(
              id: 'turn-1',
              userText: 'question',
              replies: const [
                ChatReply(text: 'first body', status: ChatTurnStatus.complete),
                ChatReply(text: 'second body', status: ChatTurnStatus.complete),
              ],
            ),
          ],
        ),
      ),
    );
    final states = document['turnLinks'][0]['replyStates'] as List;
    states[0]['mvuRange'] = {'start': 1, 'end': 5};
    states[1]['mvuRange'] = {'start': 0, 'end': 0};
    final snapshot = decode(document);
    expect(snapshot.turns.single.replies[0].variableReleaseRanges, [
      (start: 1, end: 5),
    ]);
    expect(snapshot.turns.single.replies[1].variableReleaseRanges, isEmpty);
    final encoded = ChatSessionMapper.encode(snapshot);
    final encodedStates =
        (encoded['turnLinks'] as List).single['replyStates'] as List;
    expect(encodedStates[0]['mvuRanges'], [
      {'start': 1, 'end': 5},
    ]);
    expect((encodedStates[0] as Map).containsKey('mvuRange'), isFalse);
    expect((encodedStates[1] as Map).containsKey('mvuRanges'), isFalse);
    expect(ChatSessionMapper.encode(decode(copy(encoded))), encoded);
  });
  for (final ranges in [
    [
      {'start': 0, 'end': 0},
    ],
    [
      {'start': -1, 'end': 2},
    ],
    [
      {'start': 0, 'end': 100},
    ],
    [
      {'start': 1, 'end': 4},
      {'start': 3, 'end': 5},
    ],
  ]) {
    test('legacy release range validation remains strict: $ranges', () {
      final document = copy(
        ChatSessionMapper.encode(
          storageSnapshot(
            turns: [
              ChatTurn.withReplies(
                id: 'turn-1',
                userText: 'question',
                replies: const [
                  ChatReply(text: 'body', status: ChatTurnStatus.complete),
                  ChatReply(text: 'other', status: ChatTurnStatus.complete),
                ],
              ),
            ],
          ),
        ),
      );
      document['turnLinks'][0]['replyStates'][0]['mvuRanges'] = ranges;
      expect(
        () => decode(document),
        failure(ChatSessionFailureKind.invalidRecord),
      );
    });
  }
  test('system hidden consecutive roles variables and metadata roundtrip', () {
    final stream = ChatMessageStream(
      messages: [
        for (final role in ChatMessageRole.values)
          ChatMessageRecord(
            id: 'msg-${role.name}',
            role: role,
            name: '旁白',
            hidden: role == ChatMessageRole.system,
            mes: 'b',
            swipes: const ['a', 'b'],
            swipeId: 1,
            variables: const [
              {'v': 1},
              {},
            ],
            swipeInfo: const [
              {},
              {'info': true},
            ],
            extra: const {
              'opaque': [true, null],
            },
            createdAt: DateTime.utc(2026),
          ),
      ],
      chatMetadata: const {
        'variables': {'chat': 1},
      },
      characterVariables: const {'character': 2},
    );
    final snapshot = storageSnapshot().copyWith(messageStream: stream);
    final encoded = ChatSessionMapper.encode(snapshot);
    final result = decode(copy(encoded));
    expect(result.turns, isEmpty);
    expect(result.messageStream.messages.first.hidden, isTrue);
    expect(result.messageStream.chatVariables, {'chat': 1});
    expect(result.messageStream.characterVariables, {'character': 2});
    expect(
      ChatSessionMapper.encode(ChatSession.fromSnapshot(result).snapshot()),
      encoded,
    );
  });
  final invalid = <String, void Function(Map<String, dynamic>)>{
    'old root key': (d) => d['turns'] = [],
    'missing scope': (d) => d.remove('chatMetadata'),
    'invalid scope': (d) => d['chatMetadata']['variables'] = [],
    'missing message key': (d) => (d['messages'][0] as Map).remove('extra'),
    'unknown message key': (d) => d['messages'][0]['bad'] = true,
    'role': (d) => d['messages'][0]['role'] = 'narrator',
    'unsafe id': (d) => d['messages'][0]['id'] = '../bad',
    'duplicate id': (d) => d['messages'][1]['id'] = d['messages'][0]['id'],
    'newline id': (d) => d['messages'][0]['id'] = 'msg-bad\n',
    'hidden type': (d) => d['messages'][0]['hidden'] = 1,
    'empty swipes': (d) => d['messages'][0]['swipes'] = [],
    'swipe type': (d) => d['messages'][0]['swipes'] = [1],
    'fractional swipe': (d) => d['messages'][0]['swipeId'] = 0.5,
    'swipe range': (d) => d['messages'][0]['swipeId'] = 2,
    'mes mismatch': (d) => d['messages'][0]['mes'] = 'wrong',
    'short variables': (d) => d['messages'][0]['variables'] = [],
    'short info': (d) => d['messages'][0]['swipeInfo'] = [],
    'long variables': (d) => d['messages'][0]['variables'] = [{}, {}],
    'invalid variable item': (d) => d['messages'][0]['variables'] = [null],
    'invalid info item': (d) => d['messages'][0]['swipeInfo'] = [1],
    'bad extra': (d) => d['messages'][0]['extra'] = [],
    'bad date': (d) =>
        d['messages'][0]['createdAt'] = '2026-02-30T00:00:00.000Z',
    'orphan': (d) => d['turnLinks'][0]['userMessageId'] = 'msg-missing',
    'role mismatch': (d) => d['messages'][1]['role'] = 'system',
    'hidden mismatch': (d) => d['messages'][1]['hidden'] = true,
    'missing link key': (d) => (d['turnLinks'][0] as Map).remove('sampling'),
  };
  for (final e in invalid.entries) {
    test('strictly rejects ${e.key}', () {
      final d = copy(ChatSessionMapper.encode(storageSnapshot()));
      e.value(d);
      expect(() => decode(d), failure(ChatSessionFailureKind.invalidRecord));
    });
  }
  test('bounds v16 schemas and swipe count', () {
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (d) => d['turns'][0]['selectedReply'] = 2,
      (d) => d['turns'][0]['selectedReply'] = -1,
      (d) => d['turns'][0]['selectedReply'] = 1.5,
      (d) => d['turns'][0]['replies'] = [],
      (d) => d['turns'][0]['replies'][0]['unknown'] = true,
      (d) => (d['turns'][0]['replies'][0] as Map).remove('sampling'),
      (d) => d['turns'][0]['replies'][0]['status'] = 'unknown',
    ]) {
      final d = v16();
      mutate(d);
      expect(() => decode(d), failure(ChatSessionFailureKind.invalidRecord));
    }
    final many = v16();
    many['turns'][0]['replies'] = List.filled(
      17,
      many['turns'][0]['replies'][1],
    );
    expect(() => decode(many), failure(ChatSessionFailureKind.tooLarge));
    final old = legacy(15);
    old['turns'][0]['replies'] = [];
    expect(() => decode(old), failure(ChatSessionFailureKind.invalidRecord));
  });
  test('rejects a generating selected candidate before the final turn', () {
    final document = v16();
    final turns = document['turns'] as List;
    final first = turns.single as Map<String, dynamic>;
    turns.add(<String, dynamic>{...first, 'id': 'turn-2'});
    // Detach the candidate arrays so only the first turn is generating.
    final firstReplies = copy({'replies': first['replies']})['replies'] as List;
    first['replies'] = firstReplies;
    firstReplies[1]['status'] = 'generating';
    expect(
      () => decode(document),
      failure(ChatSessionFailureKind.invalidRecord),
    );
  });
  test('checks current message and total file bounds', () {
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (d) => d['messages'][0]['swipes'] = List.filled(17, 'x'),
      (d) => d['messages'][0]['name'] = 'x' * 161,
      (d) => d['messages'] = List.filled(
        ChatMessageStream.maxMessages + 1,
        d['messages'][0],
      ),
    ]) {
      final d = copy(ChatSessionMapper.encode(storageSnapshot()));
      mutate(d);
      expect(() => decode(d), failure(ChatSessionFailureKind.tooLarge));
    }
    final bytes = List<int>.filled(ChatSessionMapper.maxFileBytes + 1, 0);
    expect(
      () => ChatSessionMapper.decode(bytes, fileId: _id),
      failure(ChatSessionFailureKind.tooLarge),
    );
  });
  test('rejects secret like opaque non JSON and checks opaque byte limits on document input', () {
    final d = copy(ChatSessionMapper.encode(storageSnapshot()));
    d['messages'][0]['extra'] = {'x': 'x' * (256 * 1024)};
    expect(() => decode(d), failure(ChatSessionFailureKind.tooLarge));
    expect(
      () => ChatMessageRecord(
        id: 'msg-invalid',
        role: ChatMessageRole.system,
        name: '',
        hidden: false,
        mes: '',
        extra: {'x': double.infinity},
        createdAt: DateTime.utc(2026),
      ),
      failure(ChatSessionFailureKind.invalidRecord),
    );
    final deep = <String, Object?>{'x': 'x' * (ChatSessionMapper.maxFileBytes)};
    expect(
      () => ChatSessionMapper.encode(
        storageSnapshot().copyWith(
          messageStream: ChatMessageStream(
            messages: [
              ChatMessageRecord(
                id: 'msg-big',
                role: ChatMessageRole.system,
                name: '',
                hidden: false,
                mes: '',
                extra: deep,
                createdAt: DateTime.utc(2026),
              ),
            ],
          ),
        ),
      ),
      throwsA(isA<ChatSessionFailure>()),
    );
  });
}
