// 验证尾部分支保留时序与墓碑，拒绝没有边界快照的较早截断。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/services/chat_session_fork.dart';
import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('fork retains all alternatives and the selected reply', () {
    final turn = ChatTurn.withReplies(id: 'turn-1', userText: 'question', selectedReply: 1,
      replies: [ChatReply(text: 'first', status: ChatTurnStatus.complete),
        ChatReply(text: 'second', status: ChatTurnStatus.complete)]);
    final source = storageSnapshot(turns: [turn]);
    var serial = 0;
    final fork = forkChatSession(source, turnId: turn.id,
      nextId: (prefix) => '$prefix-${++serial}', now: DateTime.utc(2026))!;
    expect(fork.turns.single.replies, turn.replies);
    expect(fork.turns.single.selectedReply, 1);
    expect(fork.turns.single.assistantText, 'second');
  });
  test('fork only traceable tail and map timing identity without resetting it', () {
    final source = ChatSession.fromSnapshot(storageSnapshot());
    source.turns.insert(0, const ChatTurn(id: 'turn-deleted', userText: '', assistantText: '',
      status: ChatTurnStatus.complete, userVisibility: ChatMessageVisibility.deleted,
      assistantVisibility: ChatMessageVisibility.deleted));
    final effect = WorldbookTimingState([const WorldbookTimedEffect(bookId: 'book', entryId: 'entry',
      revision: 1, activatedAt: 2, stickyUntil: 10, cooldownUntil: 20)]);
    source.worldbookTiming = WorldbookTimingCheckpoint(turnId: source.turns.last.id,
      before: const WorldbookTimingState.empty(), after: effect);
    source.draft = 'private draft';
    var serial = 0;
    String next(String prefix) => '$prefix-${++serial}';
    expect(forkChatSession(source.snapshot(), turnId: 'turn-deleted', nextId: next, now: DateTime.utc(2026)), isNull);
    final fork = forkChatSession(source.snapshot(), turnId: source.turns.last.id,
      nextId: next, now: DateTime.utc(2026))!;
    expect(fork.turns.first.userText, isEmpty);
    expect(fork.turns.first.userVisibility, ChatMessageVisibility.deleted);
    expect(fork.worldbookTiming!.after, same(effect));
    expect(fork.worldbookTiming!.turnId, fork.turns.last.id);
    expect(fork.turns.last.id, isNot(source.turns.last.id));
    expect(fork.turns.last.resourcePins, source.turns.last.resourcePins);
    expect(fork.draft, isEmpty);
    expect(fork.pluginGrants, isEmpty);
  });
}
