// 验证保存队列的快照、版本合并、错误确认及备份冻结排空和退役禁写。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_session_persistence.dart';

import '../../../../support/memory_chat_session_repository.dart';

const _character = CharacterCard(
  id: 'test',
  name: 'Test',
  description: '',
  tags: [],
  openingMessage: 'opening',
);
ChatSession _session(String id) =>
    ChatSession(_character, id: id, now: DateTime.utc(2026));
void _change(ChatSession session, String draft) {
  session.draft = draft;
  session.changed(DateTime.utc(2026, 2));
}

void main() {
  test('frozen queues only accept controlled drain and retirement forbids all saves', () async {
    final storage = MemoryChatSessionRepository();
    final session = _session('session-backup');
    final queue = ChatSessionPersistence(repository: storage, onChanged: () {});
    queue.pauseForBackup();
    expect(await queue.save(session), isFalse);
    expect(await queue.flush([session]), isFalse);
    expect(storage.saveAttempts, 0);
    expect(await queue.flush([session], allowPaused: true), isTrue);
    final saved = storage.saveAttempts;
    queue.retireAfterRestore();
    queue.resumeAfterBackup();
    _change(session, 'stale cache');
    expect(await queue.flush([session], allowPaused: true), isFalse);
    queue.dispose([session]);
    expect(storage.saveAttempts, saved);
  });

  test('accepted drain waits for every session without retrying failed records', () async {
    final storage = MemoryChatSessionRepository();
    final gate = Completer<void>();
    storage.beforeSave = (snapshot) async {
      if (snapshot.id == 'session-failed') {
        throw const ChatSessionFailure(ChatSessionFailureKind.save);
      }
      await gate.future;
    };
    final queue = ChatSessionPersistence(repository: storage, onChanged: () {});
    final failed = _session('session-failed');
    final pending = _session('session-pending');
    final first = queue.save(failed);
    final second = queue.save(pending);
    expect(await first, isFalse);
    queue.pauseForBackup();
    var drained = false;
    final draining = queue.drainAccepted().then((_) { drained = true; });
    expect(drained, isFalse);
    expect(storage.saveAttempts, 2);
    gate.complete();
    expect(await second, isTrue);
    await draining;
    expect(failed.saveFailed, isTrue);
    expect(storage.saveAttempts, 2);
    queue.retireAfterRestore();
    queue.dispose([failed, pending]);
  });

  test(
    'writing snapshot is frozen and queued revisions coalesce in order',
    () async {
      final storage = MemoryChatSessionRepository();
      final barrier = Completer<void>();
      storage.beforeSave = (snapshot) =>
          snapshot.revision == 1 ? barrier.future : Future.value();
      final session = _session('session-a');
      final queue = ChatSessionPersistence(
        repository: storage,
        onChanged: () {},
      );
      final first = queue.save(session);
      _change(session, 'revision 2');
      final second = queue.save(session);
      _change(session, 'revision 3');
      final third = queue.save(session);
      expect(storage.writes.single.draft, '');
      expect(session.saving, isTrue);
      barrier.complete();
      expect(await Future.wait([first, second, third]), [true, true, true]);
      expect(storage.writes.map((snapshot) => snapshot.revision), [1, 3]);
      expect(storage.records[session.id]!.draft, 'revision 3');
      expect(session.savedRevision, 3);
      expect(session.dirty, isFalse);
      expect(session.saving, isFalse);
      queue.dispose([session]);
    },
  );

  test(
    'older acknowledgement cannot clear newer failure or another chat error',
    () async {
      final storage = MemoryChatSessionRepository();
      final barrier = Completer<void>();
      var rejectLatest = true;
      storage.beforeSave = (snapshot) async {
        if (snapshot.id == 'session-a' && snapshot.revision == 1) {
          await barrier.future;
        }
        if (snapshot.id == 'session-a' &&
            snapshot.revision == 3 &&
            rejectLatest) {
          throw const ChatSessionFailure(ChatSessionFailureKind.save);
        }
      };
      final a = _session('session-a');
      final b = _session('session-b');
      final queue = ChatSessionPersistence(
        repository: storage,
        onChanged: () {},
      );
      final old = queue.save(a);
      _change(a, 'two');
      final mid = queue.save(a);
      _change(a, 'three');
      final latest = queue.save(a);
      barrier.complete();
      expect(await Future.wait([old, mid, latest]), [true, false, false]);
      expect(a.savedRevision, 1);
      expect(a.saveFailed, isTrue);
      expect(a.dirty, isTrue);
      expect(await queue.save(b), isTrue);
      expect(a.saveFailed, isTrue);
      expect(b.saveFailed, isFalse);
      rejectLatest = false;
      expect(await queue.save(a), isTrue);
      expect(a.savedRevision, 3);
      expect(a.saveFailed, isFalse);
      queue.dispose([a, b]);
    },
  );

  test(
    'retry acknowledgement does not hide edits newer than its snapshot',
    () async {
      final storage = MemoryChatSessionRepository()..failSave = true;
      final session = _session('session-a');
      final queue = ChatSessionPersistence(
        repository: storage,
        onChanged: () {},
      );
      expect(await queue.save(session), isFalse);
      storage.failSave = false;
      final barrier = Completer<void>();
      storage.saveBarrier = barrier.future;
      final retry = queue.save(session);
      _change(session, 'new unsaved draft');
      barrier.complete();
      expect(await retry, isTrue);
      expect(session.saveFailed, isTrue);
      expect(session.dirty, isTrue);
      storage.saveBarrier = null;
      expect(await queue.save(session), isTrue);
      expect(session.saveFailed, isFalse);
      queue.dispose([session]);
    },
  );

  testWidgets(
    'draft checkpoints batch for 500ms and terminal saves cancel timer',
    (tester) async {
      final storage = MemoryChatSessionRepository();
      final session = _session('session-a');
      final queue = ChatSessionPersistence(
        repository: storage,
        onChanged: () {},
      );
      await queue.save(session);
      _change(session, 'one');
      queue.checkpoint(session);
      await tester.pump(const Duration(milliseconds: 250));
      _change(session, 'latest');
      queue.checkpoint(session);
      await tester.pump(const Duration(milliseconds: 249));
      expect(storage.writes, hasLength(1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(storage.writes, hasLength(2));
      expect(storage.writes.last.draft, 'latest');
      _change(session, 'terminal');
      queue.checkpoint(session);
      await queue.save(session);
      await tester.pump(const Duration(seconds: 1));
      expect(storage.writes, hasLength(3));
      expect(storage.writes.last.draft, 'terminal');
      queue.dispose([session]);
    },
  );

  testWidgets(
    'a failed write is not silently retried by a previously armed timer',
    (tester) async {
      final storage = MemoryChatSessionRepository();
      final session = _session('session-a');
      final queue = ChatSessionPersistence(
        repository: storage,
        onChanged: () {},
      );
      await queue.save(session);
      final barrier = Completer<void>();
      storage.beforeSave = (ChatSessionSnapshot _) => barrier.future;
      storage.failSave = true;
      _change(session, 'pending');
      final pending = queue.save(session);
      _change(session, 'changed while saving');
      queue.checkpoint(session);
      barrier.complete();
      expect(await pending, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(storage.writes, hasLength(2));
      expect(session.saveFailed, isTrue);
      storage.failSave = false;
      storage.beforeSave = null;
      await queue.save(session);
      queue.dispose([session]);
    },
  );
}
