// 验证卡片结构写入的保真往返、回合投影、比较交换与源消息租约。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/stories/data/models/st_chat_document.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/data/services/st_chat_snapshot_adapter.dart';
import 'package:nyx/features/stories/data/services/st_chat_stream_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/stories/domain/services/chat_card_structural_plan.dart';
import 'package:nyx/features/stories/domain/services/message_api_failure.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _plan = ChatCardStructuralPlan();
const _otherSession = 'session-structure-other';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('create stays canonical and publishes only after the current-version save', () async {
    final f = await _fixture();
    final before = f.stream;
    final created = ChatMessageRecord(
      id: 'msg-test-inserted',
      role: ChatMessageRole.user,
      name: '合成用户',
      hidden: false,
      mes: '独立消息',
      createdAt: DateTime.utc(2026),
      variables: const [
        {'score': 4},
      ],
      extra: const {'synthetic': true},
    );
    final next = _plan.create(before, [created], insertBefore: 2);
    final gate = f.repository.hold();
    final write = f.commit(before, next);
    await f.repository.entered.future;
    try {
      expect(f.stream.indexOfId(created.id), -1);
      expect(f.saved.revision, 1);
      expect(f.model.canEditMessages, isFalse);
      await expectLater(f.commit(before, next), _state('stale'));
      f.model.setDraft('并发草稿');
    } finally {
      gate.complete();
    }
    expect(await write, 2);
    expect(f.stream.messages[2].id, created.id);
    expect(f.saved.messageStream.messages[2].selectedVariables, {'score': 4});
    expect(f.model.turns.map((turn) => turn.id), _turnIds(before));
    expect(f.model.draft, '合成草稿');
    expect(f.saved.draft, '合成草稿');
    expect(f.repository.attempts, 1);
    expect(
      ChatSessionMapper.encode(f.saved)['version'],
      ChatSessionMapper.currentVersion,
    );
    expect(
      ChatSessionMapper.encode(f.model.currentSession!.snapshot()),
      ChatSessionMapper.encode(f.saved),
    );
    final export = StChatStreamMapper.encode(f.saved, userName: '合成用户');
    final survivors = export.messages.toList()..removeAt(2);
    expect(
      survivors.map((row) => row.fields),
      f.document.messages.map((row) => row.fields),
    );
    expect(export.header.fields, f.document.header.fields);
  });

  test(
    'rotate complete pairs and keep all source records and turn states',
    () async {
      final f = await _fixture();
      final before = f.stream;
      final beforeDocument = ChatSessionMapper.encode(
        f.model.currentSession!.snapshot(),
      );
      final next = _plan.rotate(before, begin: 2, middle: 4, end: 6);
      expect(await f.commit(before, next, sourceIndex: 3), 2);
      expect(_turnIds(f.stream), _turnIds(before).reversed);
      expect(f.saved.messageStream.openingMessageId, before.openingMessageId);
      expect(f.saved.messageStream.chatMetadata, before.chatMetadata);
      expect(
        f.saved.messageStream.characterVariables,
        before.characterVariables,
      );
      final afterDocument = ChatSessionMapper.encode(f.saved);
      expect(
        afterDocument['turnLinks'],
        (beforeDocument['turnLinks']! as List).reversed,
      );
      final oldRows = beforeDocument['messages']! as List;
      expect(afterDocument['messages'], [
        for (final i in [0, 1, 4, 5, 2, 3]) oldRows[i],
      ]);
      expect(
        f.stream.messages.map((message) => message.id),
        next.messages.map((message) => message.id),
      );
    },
  );

  test(
    'split pairs, interleaved pairs and shifted opening are unavailable',
    () async {
      final f = await _fixture();
      final before = f.stream;
      expect(() => _plan.delete(before, [2]), _unavailable);
      expect(
        () => _plan.rotate(before, begin: 3, middle: 4, end: 5),
        _unavailable,
      );
      expect(
        () => _plan.rotate(before, begin: 0, middle: 2, end: 4),
        _unavailable,
      );
      expect(f.repository.attempts, 0);
      expect(f.saved.revision, 1);
    },
  );

  test(
    'deleted source cannot authorize another commit at the new revision',
    () async {
      final f = await _fixture(restored: true);
      final before = f.stream;
      final deletedSource = before.messages[5];
      final next = _plan.delete(before, [0, -2, -1]);
      expect(await f.commit(before, next, sourceIndex: 5), 2);
      expect(_turnIds(f.stream), [_turnIds(before).first]);
      expect(f.saved.messageStream.openingMessageId, isNull);
      expect(f.saved.messageStream.indexOfId(deletedSource.id), -1);
      expect(f.saved.restoredTurnId, isNull);
      expect(f.model.currentSession!.restoredTurnId, isNull);
      expect(f.model.draft, '合成提问乙');
      expect(f.saved.draft, '合成提问乙');
      await expectLater(
        f.commit(before, next, sourceIndex: 1),
        _state('stale'),
      );
      await expectLater(
        f.commit(before, f.stream, expected: 2, sourceIndex: 5),
        _state('stale'),
      );
      expect(f.repository.attempts, 1);
    },
  );

  test(
    'tail cannot move away from restored draft or worldbook timing',
    () async {
      for (final restored in [true, false]) {
        final f = await _fixture(restored: restored, timed: !restored);
        final before = f.stream;
        final next = _plan.rotate(before, begin: 2, middle: 4, end: 6);
        await expectLater(f.commit(before, next), _state('unavailable'));
        expect(_turnIds(f.stream), _turnIds(before));
        expect(f.repository.attempts, 0);
      }
    },
  );

  test(
    'untouched ordering is a no-op and cannot smuggle a message patch',
    () async {
      final f = await _fixture();
      final before = f.stream;
      final noop = _plan.rotate(before, begin: 2, middle: 2, end: 6);
      expect(await f.commit(before, noop), 1);
      final patched = before.copyWith(
        messages: [
          ...before.messages.take(2),
          before.messages[2].withLegacyText('伪造补丁', hidden: false),
          ...before.messages.skip(3),
        ],
      );
      await expectLater(f.commit(before, patched), _unavailable);
      expect(f.repository.attempts, 0);
    },
  );

  test(
    'existing patch entry still saves through the shared owner queue',
    () async {
      final f = await _fixture();
      final before = f.stream;
      final updated = before.messages[1].withLegacyText(
        '修改合成旁白',
        hidden: false,
      );
      expect(
        await f.model.commitCardScriptStream(
          before,
          updates: [updated],
          expectedRevision: 1,
          isCurrent: () => true,
        ),
        2,
      );
      expect(f.saved.messageStream.messages[1].mes, '修改合成旁白');
      expect(f.saved.messageStream.messages[1].extra, before.messages[1].extra);
      expect(
        f.saved.messageStream.messages[1].variables,
        before.messages[1].variables,
      );
      expect(_turnIds(f.stream), _turnIds(before));
      final next = _plan.delete(f.stream, [1]);
      expect(await f.commit(f.stream, next, expected: 2), 3);
    },
  );

  test(
    'timed checkpoint also rejects removing an earlier projected pair',
    () async {
      final f = await _fixture(timed: true);
      final before = f.stream;
      final next = _plan.delete(before, [2, 3]);
      await expectLater(f.commit(before, next), _state('unavailable'));
      expect(f.repository.attempts, 0);
      expect(f.saved.worldbookTiming!.turnId, _turnIds(before).last);
    },
  );

  test(
    'timed effects reject every canonical position change before saving',
    () async {
      final f = await _fixture(timed: true);
      final before = f.stream;
      final checkpoint = f.model.currentSession!.worldbookTiming!;
      final savedCheckpoint = f.saved.worldbookTiming!;
      expect(checkpoint.after.effects, isNotEmpty);
      final inserted = ChatMessageRecord(
        id: 'msg-timing-inserted',
        role: ChatMessageRole.system,
        name: '',
        hidden: true,
        mes: '不会推进或倒退旧计时',
        createdAt: DateTime.utc(2026),
      );
      final candidates = [
        _plan.create(before, [inserted], insertBefore: 1),
        _plan.delete(before, [1]),
        _plan.delete(before, [0]),
        // The narrator moves from before the checkpoint's user to after it.
        // Projected pairs keep exactly the same order while physical indices move.
        _plan.rotate(before, begin: 1, middle: 2, end: 5),
      ];
      for (final next in candidates) {
        expect(_turnIds(next), _turnIds(before));
        await expectLater(f.commit(before, next), _state('unavailable'));
        expect(f.repository.attempts, 0);
        expect(f.model.currentSession!.revision, 1);
        expect(f.saved.revision, 1);
        expect(f.model.currentSession!.worldbookTiming, same(checkpoint));
        expect(f.saved.worldbookTiming, same(savedCheckpoint));
        expect(
          f.stream.messages.map((message) => message.id),
          before.messages.map((message) => message.id),
        );
        expect(f.model.draft, '合成草稿');
      }
      // Identical canonical order remains a supported no-op with the effect intact.
      final noop = _plan.rotate(before, begin: 1, middle: 1, end: 6);
      expect(await f.commit(before, noop), 1);
      expect(f.repository.attempts, 0);
      expect(f.model.currentSession!.worldbookTiming, same(checkpoint));
    },
  );

  test(
    'wrong source index, stable ID or selected swipe fails before saving',
    () async {
      final f = await _fixture();
      final before = f.stream;
      final next = _plan.delete(before, [1]);
      final source = before.messages[3];
      for (final identity in [
        (2, source.id, source.swipeId),
        (3, 'msg-deleted-source', source.swipeId),
        (3, source.id, 0),
      ]) {
        await expectLater(
          f.model.commitCardScriptStructure(
            next,
            sessionId: f.id,
            expectedRevision: 1,
            sourceIndex: identity.$1,
            sourceId: identity.$2,
            sourceSwipeId: identity.$3,
            isCurrent: () => true,
          ),
          _state('stale'),
        );
      }
      expect(f.repository.attempts, 0);
    },
  );

  for (final revoke in ['document', 'session', 'backup']) {
    test('$revoke revocation during guarded save publishes nothing', () async {
      final f = await _fixture();
      final before = f.stream;
      final next = _plan.delete(before, [1]);
      final gate = f.repository.hold();
      var current = true;
      final rejected = expectLater(
        f.commit(before, next, isCurrent: () => current),
        _state('stale'),
      );
      await f.repository.entered.future;
      try {
        switch (revoke) {
          case 'document':
            current = false;
          case 'session':
            f.model.openSession(_otherSession);
          case 'backup':
            f.model.pauseForBackup();
        }
      } finally {
        gate.complete();
      }
      await rejected;
      expect(f.saved.revision, 1);
      final live = f.model.sessions.singleWhere(
        (session) => session.id == f.id,
      );
      expect(live.revision, 1);
      expect(
        live.messageStream.messages.map((row) => row.id),
        before.messages.map((row) => row.id),
      );
    });
  }

  test(
    'durable revision mismatch does not publish a stale candidate',
    () async {
      final f = await _fixture();
      final before = f.stream;
      final next = _plan.delete(before, [1]);
      final gate = f.repository.hold();
      final rejected = expectLater(
        f.commit(before, next),
        _state('save_failed'),
      );
      await f.repository.entered.future;
      try {
        f.repository.memory.records[f.id] = storageSnapshot(
          id: f.id,
          revision: 3,
        );
      } finally {
        gate.complete();
      }
      await rejected;
      expect(f.saved.revision, 3);
      expect(f.model.currentSession!.revision, 1);
      expect(f.stream.indexOfId(before.messages[1].id), 1);
    },
  );
}

final _unavailable = throwsA(
  isA<MessageApiFailure>().having(
    (error) => error.code,
    'code',
    MessageApiError.unavailable,
  ),
);

Matcher _state(String message) => throwsA(
  isA<StateError>().having((error) => error.message, 'message', message),
);

List<String> _turnIds(ChatMessageStream stream) =>
    stream.turnLinks.map((link) => link.state.id).toList();

Future<_Fixture> _fixture({bool restored = false, bool timed = false}) async {
  final document = StChatDocument(
    header: StChatHeader.fromJson({
      'chat_metadata': {
        'variables': {'score': 1},
        'absentNeighbor': null,
      },
    }),
    messages: [
      for (final row in <Map<String, Object?>>[
        {'mes': '合成开场'},
        {
          'mes': '合成旁白',
          'extra': {'type': 'narrator', 'unknown': null},
          'swipes': ['合成旁白', '合成备选', '无来源字段'],
          'swipe_id': 0,
          'variables': [
            {'flag': true},
            {},
            {'p': null},
          ],
          'swipe_info': [null, <String, Object?>{}],
        },
        {'mes': '合成提问甲', 'is_user': true},
        {
          'mes': '合成回复甲',
          'swipes': ['合成备选甲', '合成回复甲'],
          'swipe_id': 1,
          'swipe_info': [
            {},
            {'custom': null},
          ],
        },
        {'mes': '合成提问乙', 'is_user': true},
        {'mes': '合成回复乙', 'is_hidden': true},
      ])
        StChatMessage.fromJson(row),
    ],
  );
  final card = storageCharacter();
  final now = DateTime.utc(2026);
  final imported = StChatSnapshotAdapter.project(
    document,
    StChatStreamMapper.decode(document, character: card, now: now),
    character: card,
    now: now,
  ).snapshot;
  final tail = imported.turns.last.id;
  final snapshot = ChatSessionSnapshot(
    id: imported.id,
    character: card,
    opening: imported.opening,
    createdAt: now,
    updatedAt: now,
    revision: 1,
    turns: imported.turns,
    messageStream: imported.messageStream.copyWith(
      characterVariables: const {'synthetic': null},
    ),
    draft: restored ? imported.turns.last.userText : '合成草稿',
    restoredTurnId: restored ? tail : null,
    worldbookTiming: timed
        ? WorldbookTimingCheckpoint(
            turnId: tail,
            before: const WorldbookTimingState.empty(),
            after: WorldbookTimingState(const [
              WorldbookTimedEffect(
                bookId: 'book-timing',
                entryId: 'entry-timing',
                revision: 1,
                activatedAt: 5,
                stickyUntil: 8,
                cooldownUntil: 11,
              ),
            ]),
          )
        : null,
  );
  final repository = _GuardedRepository();
  repository.memory.records[snapshot.id] = _roundtrip(snapshot);
  repository.memory.records[_otherSession] = storageSnapshot(id: _otherSession);
  final generation = MemoryChatGenerationRepository();
  final model = ChatViewModel(
    connections: MemoryModelConnectionRepository(),
    generation: generation,
    sessions: repository,
  );
  addTearDown(generation.dispose);
  addTearDown(model.dispose);
  await model.ready;
  model.openSession(snapshot.id);
  return _Fixture(model, repository, document, snapshot.id);
}

ChatSessionSnapshot _roundtrip(ChatSessionSnapshot snapshot) =>
    ChatSessionMapper.decode(
      ChatSessionMapper.encodeBytes(snapshot),
      fileId: snapshot.id,
      recoverInterrupted: false,
    );

final class _Fixture {
  const _Fixture(this.model, this.repository, this.document, this.id);

  final ChatViewModel model;
  final _GuardedRepository repository;
  final StChatDocument document;
  final String id;
  ChatMessageStream get stream => model.currentSession!.messageStream;
  ChatSessionSnapshot get saved => repository.memory.records[id]!;

  Future<int> commit(
    ChatMessageStream before,
    ChatMessageStream next, {
    int expected = 1,
    int sourceIndex = 0,
    bool Function()? isCurrent,
  }) {
    final source = before.messages[sourceIndex];
    return model.commitCardScriptStructure(
      next,
      sessionId: id,
      expectedRevision: expected,
      sourceIndex: sourceIndex,
      sourceId: source.id,
      sourceSwipeId: source.swipeId,
      isCurrent: isCurrent ?? () => true,
    );
  }
}

final class _GuardedRepository
    implements ChatSessionRepository, ChatSessionGuardedWrite {
  final memory = MemoryChatSessionRepository();
  final entered = Completer<void>();
  Completer<void>? _gate;
  int attempts = 0;

  Completer<void> hold() => _gate = Completer<void>();

  @override
  Future<ChatSessionsLoadResult> loadAll() => memory.loadAll();

  @override
  Future<void> save(ChatSessionSnapshot snapshot) => memory.save(snapshot);

  @override
  Future<bool> saveGuarded(
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    attempts++;
    if (!entered.isCompleted) entered.complete();
    await _gate?.future;
    if (!isCurrent() ||
        memory.records[snapshot.id]?.revision != expectedRevision) {
      return false;
    }
    memory.records[snapshot.id] = _roundtrip(snapshot);
    return true;
  }
}
