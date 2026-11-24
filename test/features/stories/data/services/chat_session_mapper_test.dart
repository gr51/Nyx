// 验证会话文档的严格结构、枚举、大小边界、隐私和中断恢复。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

import '../../../../support/chat_session_storage_fixture.dart';

const _id = 'session-synthetic-1';

Matcher _failure(ChatSessionFailureKind kind) => throwsA(
  isA<ChatSessionFailure>().having((error) => error.kind, 'kind', kind),
);

Map<String, dynamic> _document() =>
    jsonDecode(utf8.decode(ChatSessionMapper.encodeBytes(storageSnapshot())))
        as Map<String, dynamic>;

ChatSessionSnapshot _decode(Map<String, dynamic> document) =>
    ChatSessionMapper.decode(utf8.encode(jsonEncode(document)), fileId: _id);

void main() {
  test(
    'UTF-8 round trip preserves original and rendered opening separately',
    () {
      final original = storageSnapshot(opening: '本会话的已展开开场白。');
      final bytes = ChatSessionMapper.encodeBytes(original);
      expect(utf8.decode(bytes), contains('合成角色'));
      final result = ChatSessionMapper.decode(bytes, fileId: _id);
      expect(result.opening, '本会话的已展开开场白。');
      expect(result.character.openingMessage, '你好，我是 {{char}}。');
      expect(result.character.openingForChat, '你好，我是 合成角色。');
      expect(result.character.description, original.character.description);
      expect(result.character.personality, original.character.personality);
      expect(result.character.scenario, original.character.scenario);
      expect(result.character.tags, original.character.tags);
      expect(result.character.hasLorebook, isTrue);
      expect(result.draft, original.draft);
      expect(result.turns.single.id, original.turns.single.id);
      expect(result.wasInterrupted, isFalse);
    },
  );

  test('serialized allowlist has no portrait, settings or recovery marker', () {
    final document = ChatSessionMapper.encode(
      storageSnapshot(
        character: storageCharacter(
          portraitPath: 'https://synthetic.invalid/private.png',
        ),
        wasInterrupted: true,
      ),
    );
    final json = jsonEncode(document);
    for (final field in [
      'portraitPath',
      'private.png',
      'apiKey',
      'authorization',
      'connection',
      'baseUrl',
      'wasInterrupted',
    ]) {
      expect(json, isNot(contains(field)));
    }
    expect(
      (document['character'] as Map).keys,
      unorderedEquals([
        'id',
        'name',
        'description',
        'personality',
        'scenario',
        'tags',
        'openingMessage',
        'format',
        'hasLorebook',
      ]),
    );
  });

  for (final format in CharacterCardFormat.values) {
    test('round trips character format ${format.name}', () {
      final snapshot = storageSnapshot(
        character: storageCharacter(format: format),
      );
      final result = ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(snapshot),
        fileId: _id,
      );
      expect(result.character.format, format);
    });
  }

  for (final failure in ChatFailureKind.values) {
    test('round trips failure ${failure.name}', () {
      final snapshot = storageSnapshot(
        failure: failure,
        turns: [
          ChatTurn(
            id: 'turn-1',
            userText: 'test',
            assistantText: 'partial',
            status: ChatTurnStatus.failed,
            failure: failure,
          ),
        ],
      );
      final result = ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(snapshot),
        fileId: _id,
      );
      expect(result.failure, failure);
      expect(result.turns.single.failure, failure);
    });
  }

  for (final status in ChatTurnStatus.values) {
    test('round trips or recovers status ${status.name}', () {
      final snapshot = storageSnapshot(
        turns: [
          ChatTurn(
            id: 'turn-1',
            userText: 'test',
            assistantText: 'partial',
            status: status,
            failure: switch (status) {
              ChatTurnStatus.failed => ChatFailureKind.request,
              ChatTurnStatus.truncated => ChatFailureKind.length,
              _ => null,
            },
          ),
        ],
      );
      final result = ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(snapshot),
        fileId: _id,
      );
      expect(
        result.turns.single.status,
        status == ChatTurnStatus.generating ? ChatTurnStatus.stopped : status,
      );
      expect(result.wasInterrupted, status == ChatTurnStatus.generating);
    });
  }

  test('generating recovery restores empty draft and marks interruption', () {
    final snapshot = storageSnapshot(
      draft: '',
      turns: const [
        ChatTurn(id: 'turn-1', userText: '原问题', assistantText: '部分回复'),
      ],
    );
    final bytes = ChatSessionMapper.encodeBytes(snapshot);
    final result = ChatSessionMapper.decode(bytes, fileId: _id);
    expect(result.turns.single.status, ChatTurnStatus.stopped);
    expect(result.turns.single.failure, ChatFailureKind.interrupted);
    expect(result.turns.single.assistantText, '部分回复');
    expect(result.draft, '原问题');
    expect(result.restoredTurnId, 'turn-1');
    expect(result.failure, ChatFailureKind.interrupted);
    expect(result.wasInterrupted, isTrue);
    expect(result.revision, snapshot.revision);
    expect(result.updatedAt, snapshot.updatedAt);
    final raw = ChatSessionMapper.decode(
      bytes,
      fileId: _id,
      recoverInterrupted: false,
    );
    expect(raw.turns.single.status, ChatTurnStatus.generating);
    expect(raw.wasInterrupted, isFalse);
    final savedRecovery = ChatSessionMapper.decode(
      ChatSessionMapper.encodeBytes(result),
      fileId: _id,
    );
    expect(savedRecovery.wasInterrupted, isFalse);
    expect(savedRecovery.restoredTurnId, 'turn-1');
  });

  for (final draft in ['新草稿', '   ']) {
    test('recovery never overwrites a nonempty draft ($draft)', () {
      final result = ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(
          storageSnapshot(
            draft: draft,
            turns: const [ChatTurn(id: 'turn-1', userText: '原问题')],
          ),
        ),
        fileId: _id,
      );
      expect(result.draft, draft);
      expect(result.restoredTurnId, isNull);
      expect(result.wasInterrupted, isTrue);
    });
  }

  test('existing stopped state is not spuriously recovered', () {
    final result = ChatSessionMapper.decode(
      ChatSessionMapper.encodeBytes(
        storageSnapshot(
          draft: '',
          turns: const [
            ChatTurn(
              id: 'turn-1',
              userText: '原问题',
              status: ChatTurnStatus.stopped,
            ),
          ],
        ),
      ),
      fileId: _id,
    );
    expect(result.draft, isEmpty);
    expect(result.restoredTurnId, isNull);
    expect(result.wasInterrupted, isFalse);
  });

  final invalid = <String, void Function(Map<String, dynamic>)>{
    'unsupported version': (d) => d['version'] = 6,
    'noninteger version': (d) => d['version'] = 1.0,
    'missing required null': (d) => d.remove('failure'),
    'unknown field': (d) => d['apiKey'] = 'synthetic-secret',
    'foreign id': (d) => d['id'] = 'session-other',
    'noninteger revision': (d) => d['revision'] = 1.5,
    'zero revision': (d) => d['revision'] = 0,
    'unbounded revision': (d) =>
        d['revision'] = ChatSessionMapper.maxRevision + 1,
    'invalid date': (d) => d['createdAt'] = '2026-02-30T00:00:00.000Z',
    'local date': (d) => d['createdAt'] = '2026-01-01T00:00:00.000',
    'reversed date': (d) => d['updatedAt'] = '2025-01-01T00:00:00.000Z',
    'bad character': (d) => d['character'] = [],
    'unknown format': (d) => d['character']['format'] = 'unknown',
    'bad lorebook flag': (d) => d['character']['hasLorebook'] = 1,
    'missing opening template': (d) =>
        (d['character'] as Map).remove('openingMessage'),
    'injected portrait path': (d) =>
        d['character']['portraitPath'] = '../private',
    'empty character name': (d) => d['character']['name'] = ' ',
    'empty character id': (d) => d['character']['id'] = '',
    'bad tags': (d) => d['character']['tags'] = [1],
    'bad draft': (d) => d['draft'] = null,
    'bad turns': (d) => d['turns'] = {},
    'bad turn entry': (d) => d['turns'] = [null],
    'unsafe turn id': (d) => d['turns'][0]['id'] = 'turn-../outside',
    'duplicate turn': (d) => (d['turns'] as List).add(d['turns'][0]),
    'unknown status': (d) => d['turns'][0]['status'] = 'unknown',
    'unknown failure': (d) => d['failure'] = 'unknown',
    'unknown turn failure': (d) => d['turns'][0]['failure'] = 'unknown',
    'bad failure type': (d) => d['failure'] = 4,
    'empty user text': (d) => d['turns'][0]['userText'] = ' ',
    'empty completed reply': (d) => d['turns'][0]['assistantText'] = '',
    'complete failure conflict': (d) => d['turns'][0]['failure'] = 'request',
    'failed missing failure': (d) => d['turns'][0]['status'] = 'failed',
    'truncated missing failure': (d) => d['turns'][0]['status'] = 'truncated',
    'generating failure conflict': (d) {
      d['turns'][0]['status'] = 'generating';
      d['turns'][0]['failure'] = 'request';
    },
    'nonfinal generating': (d) {
      final first = d['turns'][0] as Map<String, dynamic>;
      (d['turns'] as List).add({...first, 'id': 'turn-2'});
      first['status'] = 'generating';
    },
    'missing restored turn': (d) => d['restoredTurnId'] = 'turn-999',
    'invalid restored type': (d) => d['restoredTurnId'] = 1,
    'completed restored turn': (d) => d['restoredTurnId'] = 'turn-1',
    'mismatched restored draft': (d) {
      d['turns'][0]['status'] = 'stopped';
      d['restoredTurnId'] = 'turn-1';
    },
  };
  for (final entry in invalid.entries) {
    test('rejects ${entry.key}', () {
      final document = _document();
      entry.value(document);
      expect(
        () => _decode(document),
        _failure(ChatSessionFailureKind.invalidRecord),
      );
    });
  }

  for (final id in [
    '',
    '../outside',
    'session-../outside',
    'session-a/b',
    'session-a\\b',
    'session-a%2fb',
    'session-a.json',
    'session-UPPER',
    'session-a\n',
    'session-${'x' * 97}',
  ]) {
    test('rejects unsafe session ID ${jsonEncode(id)} in both directions', () {
      expect(
        () => ChatSessionMapper.encodeBytes(storageSnapshot(id: id)),
        _failure(ChatSessionFailureKind.invalidRecord),
      );
      final document = _document()..['id'] = id;
      expect(
        () => ChatSessionMapper.decode(
          utf8.encode(jsonEncode(document)),
          fileId: id,
        ),
        _failure(ChatSessionFailureKind.invalidRecord),
      );
    });
  }

  test('rejects malformed UTF-8, nonobject and broken JSON', () {
    for (final bytes in [
      <int>[0xff, 0xfe],
      utf8.encode('{"version":'),
      utf8.encode('[]'),
      utf8.encode('null'),
      utf8.encode('{"invalid":"\u0000"}'),
    ]) {
      expect(
        () => ChatSessionMapper.decode(bytes, fileId: _id),
        _failure(ChatSessionFailureKind.invalidRecord),
      );
    }
  });

  final oversized = <String, void Function(Map<String, dynamic>)>{
    'tags count': (d) => d['character']['tags'] = List.filled(65, 'x'),
    'tag length': (d) => d['character']['tags'] = ['x' * 121],
    'character id': (d) => d['character']['id'] = 'x' * 257,
    'character name': (d) => d['character']['name'] = 'x' * 161,
    for (final key in [
      'description',
      'personality',
      'scenario',
      'openingMessage',
    ])
      key: (d) =>
          d['character'][key] = 'x' * (ChatSessionMapper.maxCharacterText + 1),
    'rendered opening': (d) =>
        d['opening'] = 'x' * (ChatSessionMapper.maxCharacterText + 1),
    'draft': (d) => d['draft'] = 'x' * (ChatSessionMapper.maxUserText + 1),
    'user text': (d) =>
        d['turns'][0]['userText'] = 'x' * (ChatSessionMapper.maxUserText + 1),
    'assistant text': (d) => d['turns'][0]['assistantText'] =
        'x' * (ChatSessionMapper.maxAssistantText + 1),
    'turn count': (d) =>
        d['turns'] = List.filled(ChatSessionMapper.maxTurns + 1, d['turns'][0]),
  };
  for (final entry in oversized.entries) {
    test('rejects oversized ${entry.key}', () {
      final document = _document();
      entry.value(document);
      expect(
        () => _decode(document),
        _failure(ChatSessionFailureKind.tooLarge),
      );
    });
  }

  test('accepts exact string/count/revision bounds', () {
    final document = _document();
    document['revision'] = ChatSessionMapper.maxRevision;
    document['character']['id'] = 'x' * 256;
    document['character']['name'] = 'x' * 160;
    document['character']['tags'] = List.filled(64, 'x' * 120);
    for (final key in [
      'description',
      'personality',
      'scenario',
      'openingMessage',
    ]) {
      document['character'][key] = 'x' * ChatSessionMapper.maxCharacterText;
    }
    document['opening'] = 'x' * ChatSessionMapper.maxCharacterText;
    document['draft'] = 'x' * ChatSessionMapper.maxUserText;
    document['turns'][0]['userText'] = 'x' * ChatSessionMapper.maxUserText;
    document['turns'][0]['assistantText'] =
        'x' * ChatSessionMapper.maxAssistantText;
    expect(_decode(document).revision, ChatSessionMapper.maxRevision);
    final smallTurns = _document();
    smallTurns['turns'] = [
      for (var i = 0; i < ChatSessionMapper.maxTurns; i++)
        {...smallTurns['turns'][0] as Map<String, dynamic>, 'id': 'turn-$i'},
    ];
    expect(_decode(smallTurns).turns, hasLength(ChatSessionMapper.maxTurns));
  });

  test('enforces total encoded bytes and does not count UTF-16 as UTF-8', () {
    expect(
      () => ChatSessionMapper.decode(
        Uint8List(ChatSessionMapper.maxFileBytes + 1),
        fileId: _id,
      ),
      _failure(ChatSessionFailureKind.tooLarge),
    );
    final manyTurns = storageSnapshot(
      turns: [
        for (var i = 0; i < 6; i++)
          ChatTurn(
            id: 'turn-$i',
            userText: '测试',
            assistantText: '界' * ChatSessionMapper.maxAssistantText,
            status: ChatTurnStatus.complete,
          ),
      ],
    );
    expect(
      () => ChatSessionMapper.encodeBytes(manyTurns),
      _failure(ChatSessionFailureKind.tooLarge),
    );
    expect(
      () => ChatSessionMapper.encodeBytes(
        storageSnapshot(draft: 'x' * (ChatSessionMapper.maxUserText + 1)),
      ),
      _failure(ChatSessionFailureKind.tooLarge),
    );
  });
}
