// 验证尾部分支保留时序与墓碑，拒绝没有边界快照的较早截断。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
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
    source.insertTurn(0, const ChatTurn(id: 'turn-deleted', userText: '', assistantText: '',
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

  test('fork gives the copied message stream fresh identities and keeps all candidates', () {
    final source = ChatSession.fromSnapshot(storageSnapshot());
    final stream = source.messageStream;
    final assistant = stream.messages.last;
    source.replaceMessageStream(stream.copyWith(messages: [
      ...stream.messages.take(stream.messages.length - 1),
      // 目标助手楼之前的独立隐藏记录属于保留前缀。
      ChatMessageRecord(id: 'msg-hidden-before', role: ChatMessageRole.system,
        name: 'narrator', hidden: true, mes: 'aside', createdAt: assistant.createdAt),
      ChatMessageRecord(id: assistant.id, role: ChatMessageRole.assistant,
        name: assistant.name, hidden: assistant.hidden, mes: 'chosen',
        createdAt: assistant.createdAt, swipes: const ['first', 'chosen'], swipeId: 1,
        variables: const [{'candidate': 0}, {'candidate': 1}],
        swipeInfo: const [{}, {'origin': 'selected'}], extra: const {'extension': true}),
      ChatMessageRecord(id: 'msg-independent', role: ChatMessageRole.system,
        name: 'narrator', hidden: true, mes: 'aside', createdAt: assistant.createdAt),
    ], chatMetadata: const {'variables': {'chat': 'kept'}},
      characterVariables: const {'character': 'kept'}));
    var serial = 0;
    String next(String prefix) => '$prefix-${++serial}';
    final fork = forkChatSession(source.snapshot(), turnId: source.turns.last.id,
      nextId: next, now: DateTime.utc(2026))!;
    final copied = fork.messageStream;
    final copiedAssistant = copied.messages.firstWhere((message) => message.role == ChatMessageRole.assistant && message.id != copied.openingMessageId);
    expect(copiedAssistant.id, isNot(assistant.id));
    expect(copiedAssistant.swipes, ['first', 'chosen']);
    expect(copiedAssistant.swipeId, 1);
    expect(copiedAssistant.variables.last, {'candidate': 1});
    expect(copiedAssistant.swipeInfo.last, {'origin': 'selected'});
    expect(copiedAssistant.extra, {'extension': true});
    // 分支边界是目标助手楼；其后的独立消息不进入副本。
    expect(copied.messages.map((message) => message.id), isNot(contains('msg-independent')));
    expect(copied.messages,
      hasLength(source.messageStream.messages.length - 1));
    final copiedHidden = copied.messages.firstWhere((message) => message.mes == 'aside');
    expect(copiedHidden.id, isNot('msg-hidden-before'));
    expect(copiedHidden.hidden, isTrue);
    expect(copied.chatVariables, {'chat': 'kept'});
    expect(copied.characterVariables, {'character': 'kept'});
  });
}
