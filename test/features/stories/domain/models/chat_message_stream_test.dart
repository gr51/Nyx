// 验证消息下标与稳定身份、无损回合投影、独立系统消息及旧调用者合并。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_opaque_data.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

import '../../../../support/chat_session_storage_fixture.dart';

ChatMessageRecord record(
  String id, {
  ChatMessageRole role = ChatMessageRole.system,
  bool hidden = false,
}) => ChatMessageRecord(
  id: id,
  role: role,
  name: '旁白',
  hidden: hidden,
  mes: 'independent',
  extra: const {'type': 'narrator'},
  createdAt: DateTime.utc(2026),
);

void main() {
  test('external IDs are array indices while internal IDs survive insertion and deletion', () {
    final first = record('msg-first');
    final last = record('msg-last', hidden: true);
    final original = ChatMessageStream(messages: [first, last]);
    final inserted = original.copyWith(
      messages: [record('msg-new'), ...original.messages],
    );
    expect(original.messageAt(1)!.id, 'msg-last');
    expect(inserted.messageAt(2)!.id, 'msg-last');
    expect(inserted.indexOfId('msg-last'), 2);
    expect(inserted.messageAt(-1), isNull);
    expect(inserted.messageAt(3), isNull);
    expect(inserted.indexOfId('missing'), -1);
    final removed = inserted.copyWith(
      messages: inserted.messages.skip(1).toList(),
    );
    expect(removed.messageAt(1), same(last));
    expect(() => original.messages.clear(), throwsUnsupportedError);
  });

  test(
    'system narrator hidden and consecutive roles need no artificial turns',
    () {
      final stream = ChatMessageStream(
        messages: [
          record('msg-system'),
          record('msg-hidden', hidden: true),
          record('msg-assistant', role: ChatMessageRole.assistant),
          record('msg-other', role: ChatMessageRole.assistant),
        ],
      );
      expect(stream.projectTurns(), isEmpty);
      expect(stream.messages[0].extra['type'], 'narrator');
      expect(stream.messages[1].hidden, isTrue);
    },
  );

  test('old mutable session edits preserve independent messages candidates variables and identity', () {
    final snapshot = storageSnapshot();
    final base = snapshot.messageStream;
    final reply = base.messages.last;
    final candidates = ChatMessageRecord(
      id: reply.id,
      role: reply.role,
      name: reply.name,
      hidden: reply.hidden,
      mes: reply.mes,
      createdAt: reply.createdAt,
      swipes: ['older', reply.mes],
      swipeId: 1,
      variables: const [
        {'v': 1},
        {'v': 2},
      ],
      swipeInfo: const [
        {'a': true},
        {'b': true},
      ],
    );
    final stream = base.copyWith(
      messages: [
        ...base.messages.take(base.messages.length - 1),
        record('msg-narrator'),
        candidates,
      ],
      chatMetadata: const {
        'variables': {'chat': 1},
        'extension': [true],
      },
      characterVariables: const {'character': 2},
    );
    final session = ChatSession.fromSnapshot(
      snapshot.copyWith(messageStream: stream),
    );
    session.updateTurn(
      session.turns.single.id,
      (turn) => turn.withText(assistantText: 'edited'),
    );
    final saved = session.snapshot();
    final result = saved.messageStream;
    expect(result.messages.last.swipes, ['older', 'edited']);
    expect(result.messages.last.selectedVariables, {'v': 2});
    expect(result.messages.last.selectedInfo, {'b': true});
    expect(result.messages[2].id, 'msg-narrator');
    expect(result.chatVariables, {'chat': 1});
    expect(result.characterVariables, {'character': 2});
    expect(saved.turns.single.assistantText, 'edited');
    final replaced = stream.copyWith(
      messages: [
        for (final m in stream.messages)
          m.id == reply.id ? m.selectSwipe(0)! : m,
      ],
    );
    session.replaceMessageStream(replaced);
    expect(session.turns.single.assistantText, 'older');
    expect(session.snapshot().messageStream.messages.last.swipeId, 0);
  });

  test('adding a legacy turn before an existing turn and removing it keeps remaining IDs', () {
    final session = ChatSession.fromSnapshot(storageSnapshot());
    final ids = session.messageStream.messages.map((m) => m.id).toList();
    session.insertTurn(
      0,
      const ChatTurn(
        id: 'turn-inserted',
        userText: 'new',
        assistantText: 'answer',
        status: ChatTurnStatus.complete,
      ),
    );
    expect(session.snapshot().turns.first.id, 'turn-inserted');
    session.removeTurn('turn-inserted');
    expect(session.snapshot().messageStream.messages.map((m) => m.id), ids);
  });

  test('pure streams survive snapshot and session without manufacturing opening messages', () {
    final stream = ChatMessageStream(messages: [record('msg-system')]);
    final snapshot = storageSnapshot().copyWith(messageStream: stream);
    final session = ChatSession.fromSnapshot(snapshot);
    expect(snapshot.turns, isEmpty);
    expect(snapshot.opening, isEmpty);
    expect(session.snapshot().messageStream.messages.single.id, 'msg-system');
  });

  test(
    'legacy deletion clears candidates once and never resurrects old text',
    () {
      final session = ChatSession.fromSnapshot(storageSnapshot());
      final base = session.messageStream;
      final reply = base.messages.last;
      session.replaceMessageStream(
        base.copyWith(
          messages: [
            ...base.messages.take(base.messages.length - 1),
            ChatMessageRecord(
              id: reply.id,
              role: reply.role,
              name: reply.name,
              hidden: false,
              mes: reply.mes,
              createdAt: reply.createdAt,
              swipes: ['private older reply', reply.mes],
              swipeId: 1,
              variables: const [
                {'secret': 1},
                {'secret': 2},
              ],
            ),
          ],
        ),
      );
      session.updateTurn(
        session.turns.single.id,
        (turn) => turn.withVisibility(assistant: ChatMessageVisibility.deleted),
      );
      final deleted = session.snapshot().messageStream.messages.last;
      expect(deleted.swipes, ['']);
      expect(deleted.variables, [{}]);
      expect(session.snapshot().messageStream.messages.last.swipes, ['']);
      expect(session.messageStream.messages.last.selectSwipe(1), isNull);
    },
  );

  test('projection visibility retains folded and deleted states', () {
    final stream = ChatMessageStream.fromTurns(
      opening: '',
      openingVisibility: ChatMessageVisibility.deleted,
      turns: const [
        ChatTurn(
          id: 'turn-1',
          userText: 'question',
          assistantText: '',
          status: ChatTurnStatus.complete,
          userVisibility: ChatMessageVisibility.folded,
          assistantVisibility: ChatMessageVisibility.deleted,
        ),
      ],
      characterName: 'name',
      createdAt: DateTime.utc(2026),
    );
    expect(stream.opening!.hidden, isTrue);
    expect(stream.messages[1].hidden, isFalse);
    expect(stream.messages[2].hidden, isTrue);
    expect(
      stream.projectTurns().single.userVisibility,
      ChatMessageVisibility.folded,
    );
    expect(
      stream.projectTurns().single.assistantVisibility,
      ChatMessageVisibility.deleted,
    );
  });

  test(
    'already deleted streams retain aligned empty candidates and opaque data',
    () {
      final base = ChatMessageStream.fromTurns(
        opening: '',
        openingVisibility: ChatMessageVisibility.deleted,
        turns: const [
          ChatTurn(
            id: 'turn-1',
            userText: 'question',
            assistantText: '',
            status: ChatTurnStatus.complete,
            assistantVisibility: ChatMessageVisibility.deleted,
          ),
        ],
        characterName: 'name',
        createdAt: DateTime.utc(2026),
      );
      final reply = base.messages.last;
      final stream = base.copyWith(
        messages: [
          ...base.messages.take(base.messages.length - 1),
          ChatMessageRecord(
            id: reply.id,
            role: reply.role,
            name: reply.name,
            hidden: true,
            mes: '',
            createdAt: reply.createdAt,
            swipes: const ['', ''],
            swipeId: 1,
            variables: const [
              {'a': 1},
              {'a': 2},
            ],
            swipeInfo: const [
              {'order': 0},
              {'order': 1},
            ],
          ),
        ],
      );
      final session = ChatSession.fromSnapshot(
        storageSnapshot().copyWith(messageStream: stream),
      );
      expect(session.turns.single.replies, hasLength(2));
      expect(session.turns.single.selectedReply, 1);
      expect(
        session.turns.single.replies.every(
          (reply) => reply.text.isEmpty && reply.variableReleaseRanges.isEmpty,
        ),
        isTrue,
      );
      final first = session.snapshot().messageStream.messages.last;
      final second = session.snapshot().messageStream.messages.last;
      expect(first.swipes, ['', '']);
      expect(second.swipeId, 1);
      expect(second.variables, [
        {'a': 1},
        {'a': 2},
      ]);
      expect(second.swipeInfo, [
        {'order': 0},
        {'order': 1},
      ]);
    },
  );

  test('deleted candidates reject retained text or reply-variable permission in any slot', () {
    for (final unsafe in const [
      ChatReply(text: 'old body'),
      ChatReply(variableReleaseRanges: [(start: 0, end: 1)]),
    ]) {
      for (final selected in [0, 1]) {
        expect(
          () => ChatTurn.withReplies(
            id: 'turn-1',
            userText: 'question',
            replies: [const ChatReply(), unsafe],
            selectedReply: selected,
            assistantVisibility: ChatMessageVisibility.deleted,
          ),
          throwsArgumentError,
        );
      }
    }
  });

  test('rejects duplicates missing references invalid scope and excess total opaque bytes', () {
    final base = storageSnapshot().messageStream;
    expect(
      () => base.copyWith(messages: [...base.messages, base.messages.first]),
      throwsA(isA<ChatSessionFailure>()),
    );
    expect(
      () => base.copyWith(messages: base.messages.skip(1).toList()),
      throwsA(isA<ChatSessionFailure>()),
    );
    expect(
      () => base.copyWith(chatMetadata: const {'variables': []}),
      throwsA(isA<ChatSessionFailure>()),
    );
    final large = <String, Object?>{'x': 'x' * (ChatOpaqueData.maxBytes - 8)};
    expect(
      () => ChatMessageStream(
        messages: [
          for (var i = 0; i < 9; i++)
            ChatMessageRecord(
              id: 'msg-$i',
              role: ChatMessageRole.system,
              name: '',
              hidden: false,
              mes: '',
              createdAt: DateTime.utc(2026),
              extra: large,
            ),
        ],
      ),
      throwsA(
        isA<ChatSessionFailure>().having(
          (e) => e.kind,
          'kind',
          ChatSessionFailureKind.tooLarge,
        ),
      ),
    );
    expect(
      () => ChatMessageStream(
        messages: List.filled(
          ChatMessageStream.maxMessages + 1,
          record('msg-one'),
        ),
      ),
      throwsA(isA<ChatSessionFailure>()),
    );
  });
}
